#!/usr/bin/env python3
"""Web server & REST API untuk upload dan download peta pendakian gunung Indonesia."""

from __future__ import annotations

import base64
import csv
import gzip
import tempfile
import hmac
import html
import io
import json
import os
import re
import secrets
import sqlite3
import time
import uuid
import urllib.parse
import urllib.request
from datetime import datetime, timedelta, timezone
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.parse import parse_qs, urlparse

BASE_DIR = Path(__file__).resolve().parent
STATIC_DIR = BASE_DIR / "static"
DEFAULT_DB_PATH = BASE_DIR / "maps.db"


def _load_dotenv(env_path: Path = BASE_DIR / ".env") -> None:
    """Muat variabel dari file .env jika ada (tanpa menimpa env yang sudah diset)."""
    if not env_path.is_file():
        return
    for raw_line in env_path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, val = line.split("=", 1)
        key = key.strip()
        val = val.strip().strip('"').strip("'")
        if key and key not in os.environ:
            os.environ[key] = val


_load_dotenv()


def _is_mysql_enabled() -> bool:
    return bool(os.environ.get("MYSQL_HOST", "").strip())


class _Row:
    """Row wrapper yang mendukung akses indeks (row[0]) dan nama kolom (row['col']) untuk SQLite & MySQL."""

    def __init__(self, columns: list[str], values: tuple[Any, ...]) -> None:
        self._cols = columns
        self._vals = values
        self._map = dict(zip(columns, values))

    def __getitem__(self, key: str | int) -> Any:
        return self._vals[key] if isinstance(key, int) else self._map[key]

    def keys(self) -> list[str]:
        return self._cols

    def __iter__(self):
        return iter(self._vals)


class _DbCursor:
    def __init__(self, raw_cur: Any, use_row_wrapper: bool) -> None:
        self._cur = raw_cur
        self._use_row = use_row_wrapper

    @property
    def rowcount(self) -> int:
        return int(getattr(self._cur, "rowcount", 0))

    def _wrap(self, row: Any) -> Any:
        if row is None or not self._use_row or not self._cur.description:
            return row
        cols = [d[0] for d in self._cur.description]
        return _Row(cols, tuple(row))

    def fetchone(self) -> Any:
        return self._wrap(self._cur.fetchone())

    def fetchall(self) -> list[Any]:
        rows = self._cur.fetchall()
        if not self._use_row or not self._cur.description:
            return list(rows)
        cols = [d[0] for d in self._cur.description]
        return [_Row(cols, tuple(r)) for r in rows]


class _DbConn:
    """Wrapper koneksi database terpadu (MySQL via PyMySQL atau SQLite)."""

    def __init__(self, raw_conn: Any, is_mysql: bool) -> None:
        self._conn = raw_conn
        self.is_mysql = is_mysql
        self.row_factory: Any = None

    def _translate(self, sql: str, has_params: bool = False) -> str:
        if not self.is_mysql:
            return sql
        out = sql
        if has_params:
            out = out.replace("%", "%%").replace("?", "%s")
        out = out.replace("INSERT OR IGNORE INTO", "INSERT IGNORE INTO")
        out = re.sub(
            r"ON\s+CONFLICT\s*\([^)]+\)\s+DO\s+UPDATE\s+SET\s+`?value`?\s*=\s*excluded\.`?value`?",
            "ON DUPLICATE KEY UPDATE `value` = VALUES(`value`)",
            out,
            flags=re.IGNORECASE,
        )
        return out

    def execute(self, sql: str, params: tuple[Any, ...] | list[Any] = ()) -> _DbCursor:
        if not self.is_mysql:
            self._conn.row_factory = self.row_factory
        cur = self._conn.cursor()
        if self.is_mysql:
            if params:
                cur.execute(self._translate(sql, has_params=True), tuple(params))
            else:
                cur.execute(self._translate(sql, has_params=False))
        else:
            cur.execute(sql, tuple(params))
        return _DbCursor(cur, self.is_mysql and self.row_factory is not None)

    def commit(self) -> None:
        self._conn.commit()

    def rollback(self) -> None:
        self._conn.rollback()

    def close(self) -> None:
        self._conn.close()

    def __enter__(self) -> "_DbConn":
        return self

    def __exit__(self, exc_type: Any, exc_val: Any, exc_tb: Any) -> None:
        try:
            if exc_type is None:
                self._conn.commit()
            else:
                self._conn.rollback()
        finally:
            if self.is_mysql:
                self._conn.close()


def open_db(db_path: Path = DEFAULT_DB_PATH) -> _DbConn:
    if _is_mysql_enabled():
        import pymysql

        raw = pymysql.connect(
            host=os.environ.get("MYSQL_HOST", "mysql"),
            port=int(os.environ.get("MYSQL_PORT", "3306")),
            user=os.environ.get("MYSQL_USER", "peta_user"),
            password=os.environ.get("MYSQL_PASSWORD", ""),
            database=os.environ.get("MYSQL_DATABASE", "peta_offline"),
            charset="utf8mb4",
            autocommit=False,
        )
        return _DbConn(raw, is_mysql=True)

    raw_sq = sqlite3.connect(db_path)
    return _DbConn(raw_sq, is_mysql=False)


def _get_table_columns(conn: _DbConn, table_name: str) -> set[str]:
    if conn.is_mysql:
        return {r[0] for r in conn.execute(f"SHOW COLUMNS FROM {table_name}").fetchall()}
    return {r[1] for r in conn.execute(f"PRAGMA table_info({table_name})").fetchall()}


def _migrate_sqlite_to_mysql(mysql_conn: _DbConn, sqlite_path: Path) -> None:
    """Salin semua data existing dari SQLite maps.db ke MySQL saat migrasi awal."""
    if not sqlite_path.exists():
        return
    with sqlite3.connect(sqlite_path) as sq:
        sq.row_factory = sqlite3.Row
        tables = [
            "hiking_maps",
            "blog_posts",
            "osm_trail_cache",
            "site_settings",
            "nature_quotes",
            "survival_guides",
            "quiz_questions",
            "admin_audit_logs",
            "outdoor_products",
        ]
        existing_tables = {
            r[0]
            for r in sq.execute(
                "SELECT name FROM sqlite_master WHERE type='table'"
            ).fetchall()
        }
        for tbl in tables:
            if tbl not in existing_tables:
                continue
            rows = sq.execute(f"SELECT * FROM {tbl}").fetchall()
            if not rows:
                continue
            cols = list(rows[0].keys())
            col_list = ", ".join(f"`{c}`" for c in cols)
            placeholders = ", ".join(["%s"] * len(cols))
            sql = f"INSERT IGNORE INTO `{tbl}` ({col_list}) VALUES ({placeholders})"
            cur = mysql_conn._conn.cursor()
            for r in rows:
                cur.execute(sql, tuple(r[c] for c in cols))


def init_db(db_path: Path = DEFAULT_DB_PATH) -> None:
    """Inisialisasi tabel database (MySQL atau SQLite) dan migrasi data awal."""
    if not _is_mysql_enabled():
        db_path.parent.mkdir(parents=True, exist_ok=True)
    pk_type = "VARCHAR(191) PRIMARY KEY" if _is_mysql_enabled() else "TEXT PRIMARY KEY"
    long_txt = "LONGTEXT" if _is_mysql_enabled() else "TEXT"
    auto_pk = "INT AUTO_INCREMENT PRIMARY KEY" if _is_mysql_enabled() else "INTEGER PRIMARY KEY AUTOINCREMENT"
    tbl_suffix = " ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci" if _is_mysql_enabled() else ""

    with open_db(db_path) as conn:
        conn.execute(
            f"""
            CREATE TABLE IF NOT EXISTS hiking_maps (
                id {pk_type},
                mountain_name TEXT NOT NULL,
                province TEXT NOT NULL,
                island TEXT NOT NULL,
                elevation_mdpl INTEGER NOT NULL,
                trail_name TEXT NOT NULL,
                difficulty TEXT NOT NULL,
                uploader_name TEXT NOT NULL,
                description {long_txt} NOT NULL,
                posts_json {long_txt} NOT NULL,
                trail_status VARCHAR(64) NOT NULL DEFAULT 'Buka',
                simaksi_info VARCHAR(512) NOT NULL DEFAULT 'Registrasi Basecamp',
                image_url VARCHAR(512) NOT NULL DEFAULT '',
                is_approved INTEGER NOT NULL DEFAULT 1,
                download_count INTEGER NOT NULL DEFAULT 0,
                created_at VARCHAR(64) NOT NULL
            ){tbl_suffix}
            """
        )
        cols = _get_table_columns(conn, "hiking_maps")
        if "trail_status" not in cols:
            conn.execute(
                "ALTER TABLE hiking_maps ADD COLUMN trail_status VARCHAR(64) NOT NULL DEFAULT 'Buka'"
            )
        if "simaksi_info" not in cols:
            conn.execute(
                "ALTER TABLE hiking_maps ADD COLUMN simaksi_info TEXT NOT NULL DEFAULT 'Registrasi Basecamp'"
            )
        if "image_url" not in cols:
            conn.execute(
                "ALTER TABLE hiking_maps ADD COLUMN image_url VARCHAR(512) NOT NULL DEFAULT ''"
            )
        if "is_approved" not in cols:
            conn.execute(
                "ALTER TABLE hiking_maps ADD COLUMN is_approved INTEGER NOT NULL DEFAULT 1"
            )

        conn.execute(
            f"""
            CREATE TABLE IF NOT EXISTS blog_posts (
                id {pk_type},
                title TEXT NOT NULL,
                category VARCHAR(120) NOT NULL,
                mountain_name TEXT NOT NULL,
                author TEXT NOT NULL,
                summary {long_txt} NOT NULL,
                content {long_txt} NOT NULL,
                image_url VARCHAR(512) NOT NULL DEFAULT '',
                is_published INTEGER NOT NULL DEFAULT 1,
                created_at VARCHAR(64) NOT NULL,
                updated_at VARCHAR(64) NOT NULL
            ){tbl_suffix}
            """
        )
        blog_cols = _get_table_columns(conn, "blog_posts")
        if "image_url" not in blog_cols:
            conn.execute(
                "ALTER TABLE blog_posts ADD COLUMN image_url VARCHAR(512) NOT NULL DEFAULT ''"
            )

        conn.execute(
            f"""
            CREATE TABLE IF NOT EXISTS osm_trail_cache (
                map_id {pk_type},
                polylines_json {long_txt} NOT NULL,
                fetched_at VARCHAR(64) NOT NULL
            ){tbl_suffix}
            """
        )

        conn.execute(
            f"""
            CREATE TABLE IF NOT EXISTS site_settings (
                `key` {pk_type},
                `value` {long_txt} NOT NULL
            ){tbl_suffix}
            """
        )

        conn.execute(
            f"""
            CREATE TABLE IF NOT EXISTS nature_quotes (
                id {pk_type},
                quote {long_txt} NOT NULL,
                author TEXT NOT NULL,
                tag VARCHAR(120) NOT NULL,
                is_active INTEGER NOT NULL DEFAULT 1,
                created_at VARCHAR(64) NOT NULL,
                updated_at VARCHAR(64) NOT NULL
            ){tbl_suffix}
            """
        )

        conn.execute(
            f"""
            CREATE TABLE IF NOT EXISTS survival_guides (
                id {pk_type},
                title TEXT NOT NULL,
                category VARCHAR(120) NOT NULL,
                badge_style VARCHAR(255) NOT NULL DEFAULT '',
                summary {long_txt} NOT NULL,
                steps_json {long_txt} NOT NULL,
                warnings_json {long_txt} NOT NULL,
                youtube_url VARCHAR(512) NOT NULL DEFAULT '',
                visuals_json {long_txt},
                is_active INTEGER NOT NULL DEFAULT 1,
                created_at VARCHAR(64) NOT NULL,
                updated_at VARCHAR(64) NOT NULL
            ){tbl_suffix}
            """
        )
        surv_cols = _get_table_columns(conn, "survival_guides")
        if "youtube_url" not in surv_cols:
            conn.execute(
                "ALTER TABLE survival_guides ADD COLUMN youtube_url TEXT NOT NULL DEFAULT ''"
            )
        if "visuals_json" not in surv_cols:
            conn.execute(
                "ALTER TABLE survival_guides ADD COLUMN visuals_json LONGTEXT NOT NULL"
            )

        conn.execute(
            f"""
            CREATE TABLE IF NOT EXISTS quiz_questions (
                id {pk_type},
                cat VARCHAR(120) NOT NULL,
                q {long_txt} NOT NULL,
                opts_json {long_txt} NOT NULL,
                ans INTEGER NOT NULL DEFAULT 0,
                is_active INTEGER NOT NULL DEFAULT 1,
                created_at VARCHAR(64) NOT NULL,
                updated_at VARCHAR(64) NOT NULL
            ){tbl_suffix}
            """
        )

        conn.execute(
            f"""
            CREATE TABLE IF NOT EXISTS quiz_attempts (
                id {pk_type},
                participant_name TEXT NOT NULL,
                social_platform VARCHAR(64) NOT NULL,
                social_handle VARCHAR(191) NOT NULL,
                exec_code VARCHAR(64) NOT NULL,
                score_pct INTEGER NOT NULL DEFAULT 0,
                correct_count INTEGER NOT NULL DEFAULT 0,
                predicate VARCHAR(120) NOT NULL,
                created_at VARCHAR(64) NOT NULL
            ){tbl_suffix}
            """
        )

        conn.execute(
            f"""
            CREATE TABLE IF NOT EXISTS admin_audit_logs (
                id {auto_pk},
                action VARCHAR(120) NOT NULL,
                detail {long_txt} NOT NULL,
                created_at VARCHAR(64) NOT NULL
            ){tbl_suffix}
            """
        )

        conn.execute(
            f"""
            CREATE TABLE IF NOT EXISTS outdoor_products (
                id {pk_type},
                name TEXT NOT NULL,
                category VARCHAR(120) NOT NULL,
                price_label VARCHAR(120) NOT NULL,
                description {long_txt} NOT NULL,
                image_url VARCHAR(512) NOT NULL DEFAULT '',
                shopee_url VARCHAR(512) NOT NULL DEFAULT '',
                tiktok_url VARCHAR(512) NOT NULL DEFAULT '',
                is_active INTEGER NOT NULL DEFAULT 1,
                click_count INTEGER NOT NULL DEFAULT 0,
                created_at VARCHAR(64) NOT NULL
            ){tbl_suffix}
            """
        )
        prod_cols = _get_table_columns(conn, "outdoor_products")
        if "click_count" not in prod_cols:
            conn.execute(
                "ALTER TABLE outdoor_products ADD COLUMN click_count INTEGER NOT NULL DEFAULT 0"
            )

        # Migrasi otomatis data SQLite lama ke MySQL jika MySQL masih kosong
        if conn.is_mysql and conn.execute("SELECT COUNT(*) FROM hiking_maps").fetchone()[0] == 0:
            _migrate_sqlite_to_mysql(conn, db_path)

        count = conn.execute("SELECT COUNT(*) FROM hiking_maps").fetchone()[0]
        if count == 0:
            _seed_initial_maps(conn)
        else:
            _seed_open_mountains(conn)

        blog_count = conn.execute("SELECT COUNT(*) FROM blog_posts").fetchone()[0]
        if blog_count == 0:
            _seed_initial_blogs(conn)
        else:
            _seed_open_blogs(conn)

        if conn.execute("SELECT COUNT(*) FROM nature_quotes").fetchone()[0] == 0:
            _seed_initial_quotes(conn)

        if conn.execute("SELECT COUNT(*) FROM survival_guides").fetchone()[0] == 0:
            _seed_initial_survival(conn)

        if conn.execute("SELECT COUNT(*) FROM quiz_questions").fetchone()[0] == 0:
            _seed_initial_quiz(conn)

        prod_count = conn.execute("SELECT COUNT(*) FROM outdoor_products").fetchone()[0]
        if prod_count == 0:
            _seed_initial_products(conn)
        else:
            _ensure_featured_carrier_product(conn, datetime.now(timezone.utc).isoformat())
            for pid, img in [
                ("jaket-gunung-waterproof", "/static/images/products/jaket-gunung.jpg"),
                ("tenda-dome-2-3p", "/static/images/products/tenda-dome.jpg"),
                ("sleeping-bag-polar", "/static/images/products/sleeping-bag.jpg"),
                ("kompor-windproof-nesting", "/static/images/products/kompor-nesting.jpg"),
                ("headlamp-led-outdoor", "/static/images/products/headlamp-led.jpg"),
                ("sepatu-hiking-grip", "/static/images/products/sepatu-hiking.jpg"),
            ]:
                conn.execute(
                    "UPDATE outdoor_products SET image_url = ? WHERE id = ? AND image_url = ''",
                    (img, pid),
                )


def _seed_initial_maps(conn: sqlite3.Connection) -> None:
    now = datetime.now(timezone.utc).isoformat()
    seeds = [
        {
            "id": "semeru-ranupani",
            "mountain_name": "Gunung Semeru",
            "province": "Jawa Timur",
            "island": "Jawa",
            "elevation_mdpl": 3676,
            "trail_name": "Jalur Ranu Pani",
            "difficulty": "Berat",
            "trail_status": "Buka",
            "simaksi_info": "Rp 29.000 - Rp 34.000 (Booking TNBTS)",
            "uploader_name": "Tim Peta Gunung ID",
            "description": "Jalur klasik Ranu Pani - Ranu Kumbolo - Kalimati - Puncak Mahameru.",
            "posts": [
                {
                    "id": "bc",
                    "name": "Basecamp Ranu Pani",
                    "elevationMdpl": 2100,
                    "latitude": -8.0156,
                    "longitude": 112.9486,
                    "type": "basecamp",
                    "estimatedTime": "Start",
                    "notes": "Pos pemeriksaan TNBTS.",
                },
                {
                    "id": "kumbolo",
                    "name": "Ranu Kumbolo",
                    "elevationMdpl": 2390,
                    "latitude": -8.0497,
                    "longitude": 112.9203,
                    "type": "camp",
                    "estimatedTime": "4 jam",
                    "notes": "Danau & area camp utama.",
                },
                {
                    "id": "kalimati",
                    "name": "Kalimati",
                    "elevationMdpl": 2700,
                    "latitude": -8.0819,
                    "longitude": 112.9219,
                    "type": "camp",
                    "estimatedTime": "3 jam",
                    "notes": "Camp terakhir sebelum summit attack.",
                },
                {
                    "id": "summit",
                    "name": "Puncak Mahameru",
                    "elevationMdpl": 3676,
                    "latitude": -8.1077,
                    "longitude": 112.9224,
                    "type": "summit",
                    "estimatedTime": "5 jam",
                    "notes": "Puncak tertinggi Pulau Jawa.",
                },
            ],
        },
        {
            "id": "rinjani-sembalun",
            "mountain_name": "Gunung Rinjani",
            "province": "Nusa Tenggara Barat",
            "island": "Bali & Nusa Tenggara",
            "elevation_mdpl": 3726,
            "trail_name": "Jalur Sembalun",
            "difficulty": "Berat",
            "trail_status": "Buka",
            "simaksi_info": "Rp 20.000 (e-Rinjani TNGR)",
            "uploader_name": "Tim Peta Gunung ID",
            "description": "Jalur Sembalun menuju Pelawangan dan Puncak Rinjani.",
            "posts": [
                {
                    "id": "bc",
                    "name": "Basecamp Sembalun Lawang",
                    "elevationMdpl": 1156,
                    "latitude": -8.3672,
                    "longitude": 116.5331,
                    "type": "basecamp",
                    "estimatedTime": "Start",
                    "notes": "Check-in e-Rinjani TNGR.",
                },
                {
                    "id": "pos2",
                    "name": "Pos 2 (Tengengean)",
                    "elevationMdpl": 1500,
                    "latitude": -8.3871,
                    "longitude": 116.4945,
                    "type": "waterSource",
                    "estimatedTime": "3.5 jam",
                    "notes": "Sumber air sungai kecil.",
                },
                {
                    "id": "pelawangan",
                    "name": "Pelawangan Sembalun",
                    "elevationMdpl": 2639,
                    "latitude": -8.4045,
                    "longitude": 116.4658,
                    "type": "camp",
                    "estimatedTime": "4.5 jam",
                    "notes": "Area camp utama menghadap Danau Segara Anak.",
                },
                {
                    "id": "summit",
                    "name": "Puncak Rinjani",
                    "elevationMdpl": 3726,
                    "latitude": -8.4113,
                    "longitude": 116.4574,
                    "type": "summit",
                    "estimatedTime": "4 jam",
                    "notes": "Jalur pasir vulkanik curam.",
                },
            ],
        },
        {
            "id": "gede-cibodas",
            "mountain_name": "Gunung Gede Pangrango",
            "province": "Jawa Barat",
            "island": "Jawa",
            "elevation_mdpl": 2958,
            "trail_name": "Jalur Cibodas",
            "difficulty": "Sedang",
            "trail_status": "Buka",
            "simaksi_info": "Rp 29.000 - Rp 34.000 (booking.gedepangrango.org)",
            "uploader_name": "Tim Peta Gunung ID",
            "description": "Jalur populer Taman Nasional Gunung Gede Pangrango melewati Telaga Biru, Air Terjun Cibeureum, Kandang Badak, hingga Puncak Gede dan Alun-alun Suryakencana.",
            "posts": [
                {
                    "id": "bc-cibodas",
                    "name": "Basecamp Cibodas (TNGGP)",
                    "elevationMdpl": 1350,
                    "latitude": -6.7376,
                    "longitude": 107.0056,
                    "type": "basecamp",
                    "estimatedTime": "Start",
                    "notes": "Registrasi SIMAKSI online & pemeriksaan barang bawaan.",
                },
                {
                    "id": "telaga-biru",
                    "name": "Telaga Biru",
                    "elevationMdpl": 1575,
                    "latitude": -6.7495,
                    "longitude": 106.9942,
                    "type": "waterSource",
                    "estimatedTime": "45 menit",
                    "notes": "Danau kecil berwarna kebiruan di tengah hutan.",
                },
                {
                    "id": "kandang-badak",
                    "name": "Kandang Badak",
                    "elevationMdpl": 2395,
                    "latitude": -6.7745,
                    "longitude": 106.9762,
                    "type": "camp",
                    "estimatedTime": "3.5 jam",
                    "notes": "Area camp utama & sumber air sebelum summit attack.",
                },
                {
                    "id": "summit-gede",
                    "name": "Puncak Gunung Gede",
                    "elevationMdpl": 2958,
                    "latitude": -6.7889,
                    "longitude": 106.9825,
                    "type": "summit",
                    "estimatedTime": "2 jam",
                    "notes": "Kawah aktif & pemandangan Alun-alun Suryakencana.",
                },
            ],
        },
    ]

    for s in seeds:
        conn.execute(
            """
            INSERT INTO hiking_maps (
                id, mountain_name, province, island, elevation_mdpl,
                trail_name, difficulty, trail_status, simaksi_info,
                uploader_name, description, posts_json, download_count, created_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?)
            """,
            (
                s["id"],
                s["mountain_name"],
                s["province"],
                s["island"],
                s["elevation_mdpl"],
                s["trail_name"],
                s["difficulty"],
                s.get("trail_status", "Buka"),
                s.get("simaksi_info", "Registrasi Basecamp"),
                s["uploader_name"],
                s["description"],
                json.dumps(s["posts"], ensure_ascii=False),
                now,
            ),
        )
    _seed_open_mountains(conn)


def _seed_open_mountains(conn: sqlite3.Connection) -> None:
    seed_file = BASE_DIR / "open_mountains_seed.json"
    if not seed_file.exists():
        return
    now = datetime.now(timezone.utc).isoformat()
    try:
        items = json.loads(seed_file.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return
    for s in items:
        posts_json = json.dumps(s["posts"], ensure_ascii=False)
        conn.execute(
            """
            INSERT OR IGNORE INTO hiking_maps (
                id, mountain_name, province, island, elevation_mdpl,
                trail_name, difficulty, trail_status, simaksi_info, image_url,
                uploader_name, description, posts_json, download_count, created_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?)
            """,
            (
                s["id"],
                s["mountain_name"],
                s["province"],
                s["island"],
                s["elevation_mdpl"],
                s["trail_name"],
                s["difficulty"],
                s.get("trail_status", "Buka"),
                s.get("simaksi_info", "Registrasi Resmi Basecamp"),
                s.get("image_url", ""),
                s.get("uploader_name", "Wikidata Open Data (CC0)"),
                s["description"],
                posts_json,
                now,
            ),
        )
        conn.execute(
            """
            UPDATE hiking_maps
            SET posts_json = ?,
                image_url = CASE WHEN image_url = '' THEN ? ELSE image_url END
            WHERE id = ? AND uploader_name = 'Wikidata Open Data (CC0)'
            """,
            (posts_json, s.get("image_url", ""), s["id"]),
        )


def _ensure_featured_carrier_product(conn: sqlite3.Connection, created_at: str) -> None:
    """Pastikan produk unggulan Tas Gunung Sindoro 45L Arei tersedia di urutan pertama."""
    conn.execute(
        """
        INSERT OR IGNORE INTO outdoor_products (
            id, name, category, price_label, description,
            image_url, shopee_url, tiktok_url, is_active, created_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 1, ?)
        """,
        (
            "carrier-sindoro-45l-arei",
            "Tas Gunung / Carrier Premium Sindoro 45 Liter Arei Outdoorgear",
            "Sepatu & Tas",
            "Cek Promo TikTok Shop",
            "Carrier kapasitas 45 Liter dari Arei Outdoorgear untuk pendakian 1–3 hari. Backsystem nyaman, kompartemen luas, dan material tangguh.",
            "",
            "",
            "https://vt.tokopedia.com/t/ZS9mB4XuNyv15-73znB/",
            created_at,
        ),
    )


def _seed_initial_products(conn: sqlite3.Connection) -> None:
    now_dt = datetime.now(timezone.utc)
    now = now_dt.isoformat()
    _ensure_featured_carrier_product(conn, (now_dt + timedelta(seconds=1)).isoformat())
    products = [
        {
            "id": "jaket-gunung-waterproof",
            "name": "Jaket Gunung Windproof & Waterproof",
            "category": "Pakaian & Jaket",
            "price_label": "Rp 249.000",
            "description": "Outer layer tahan angin dan hujan ringan dengan seam-seal untuk cuaca puncak.",
            "image_url": "/static/images/products/jaket-gunung.jpg",
            "shopee_url": "https://shopee.co.id/search?keyword=jaket+gunung+waterproof",
            "tiktok_url": "https://www.tiktok.com/search?q=jaket+gunung+waterproof",
        },
        {
            "id": "tenda-dome-2-3p",
            "name": "Tenda Dome Camping Double Layer (2–3 Orang)",
            "category": "Tenda & Tidur",
            "price_label": "Rp 485.000",
            "description": "Frame alloy/fiberglass kokoh, double layer tahan badai hujan, ringan dibawa.",
            "image_url": "/static/images/products/tenda-dome.jpg",
            "shopee_url": "https://shopee.co.id/search?keyword=tenda+gunung+double+layer",
            "tiktok_url": "https://www.tiktok.com/search?q=tenda+gunung+double+layer",
        },
        {
            "id": "sleeping-bag-polar",
            "name": "Sleeping Bag Polar Bulu Hangat",
            "category": "Tenda & Tidur",
            "price_label": "Rp 135.000",
            "description": "Nyaman untuk suhu 5–15°C, mencegah hipotermia saat bermalam di pos camp.",
            "image_url": "/static/images/products/sleeping-bag.jpg",
            "shopee_url": "https://shopee.co.id/search?keyword=sleeping+bag+gunung+polar",
            "tiktok_url": "https://www.tiktok.com/search?q=sleeping+bag+gunung",
        },
        {
            "id": "kompor-windproof-nesting",
            "name": "Kompor Portable Windproof + Nesting Set",
            "category": "Masak & Logistik",
            "price_label": "Rp 165.000",
            "description": "Paket kompor mawar tahan angin dan panci lipat ringan untuk masak air & logistik.",
            "image_url": "/static/images/products/kompor-nesting.jpg",
            "shopee_url": "https://shopee.co.id/search?keyword=kompor+portable+gunung+nesting",
            "tiktok_url": "https://www.tiktok.com/search?q=kompor+portable+gunung",
        },
        {
            "id": "headlamp-led-outdoor",
            "name": "Headlamp LED Rechargeable Tahan Air",
            "category": "Penerangan & Navigasi",
            "price_label": "Rp 89.000",
            "description": "Wajib untuk summit attack dini hari, baterai awet dan mode SOS darurat.",
            "image_url": "/static/images/products/headlamp-led.jpg",
            "shopee_url": "https://shopee.co.id/search?keyword=headlamp+gunung+waterproof",
            "tiktok_url": "https://www.tiktok.com/search?q=headlamp+gunung",
        },
        {
            "id": "sepatu-hiking-grip",
            "name": "Sepatu Gunung Anti-Slip Waterproof",
            "category": "Sepatu & Tas",
            "price_label": "Rp 345.000",
            "description": "Sol karet ber-grip dalam untuk jalur tanah licin, akar, dan batuan vulkanik.",
            "image_url": "/static/images/products/sepatu-hiking.jpg",
            "shopee_url": "https://shopee.co.id/search?keyword=sepatu+gunung+hiking+anti+slip",
            "tiktok_url": "https://www.tiktok.com/search?q=sepatu+gunung+hiking",
        },
    ]
    for p in products:
        conn.execute(
            """
            INSERT INTO outdoor_products (
                id, name, category, price_label, description,
                image_url, shopee_url, tiktok_url, is_active, created_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 1, ?)
            """,
            (
                p["id"],
                p["name"],
                p["category"],
                p["price_label"],
                p["description"],
                p["image_url"],
                p["shopee_url"],
                p["tiktok_url"],
                now,
            ),
        )


def _product_row_to_dict(row: sqlite3.Row) -> dict[str, Any]:
    return {
        "id": row["id"],
        "name": row["name"],
        "category": row["category"],
        "price_label": row["price_label"],
        "description": row["description"],
        "image_url": row["image_url"],
        "shopee_url": row["shopee_url"],
        "tiktok_url": row["tiktok_url"],
        "is_active": bool(row["is_active"]),
        "click_count": int(row["click_count"]) if "click_count" in row.keys() else 0,
        "created_at": row["created_at"],
    }


def validate_product_payload(payload: dict[str, Any]) -> tuple[bool, str]:
    for field, label in [
        ("name", "Nama produk"),
        ("category", "Kategori"),
        ("price_label", "Harga"),
        ("description", "Deskripsi"),
    ]:
        if not str(payload.get(field) or "").strip():
            return False, f"{label} wajib diisi."
    if not str(payload.get("shopee_url") or "").strip() and not str(payload.get("tiktok_url") or "").strip():
        return False, "Minimal isi salah satu link Shopee atau TikTok Shop."
    return True, ""


def _insert_product_record(conn: sqlite3.Connection, payload: dict[str, Any]) -> dict[str, Any]:
    """Validasi sudah dilakukan; simpan satu produk ke tabel outdoor_products."""
    prod_id = _safe_filename(str(payload["name"])) + "-" + uuid.uuid4().hex[:6]
    now = datetime.now(timezone.utc).isoformat()
    is_active = 1 if payload.get("is_active", True) else 0
    record = {
        "id": prod_id,
        "name": str(payload["name"]).strip(),
        "category": str(payload["category"]).strip(),
        "price_label": str(payload["price_label"]).strip(),
        "description": str(payload["description"]).strip(),
        "image_url": str(payload.get("image_url") or "").strip(),
        "shopee_url": str(payload.get("shopee_url") or "").strip(),
        "tiktok_url": str(payload.get("tiktok_url") or "").strip(),
        "is_active": bool(is_active),
        "click_count": 0,
        "created_at": now,
    }
    conn.execute(
        """
        INSERT INTO outdoor_products (
            id, name, category, price_label, description,
            image_url, shopee_url, tiktok_url, is_active, created_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """,
        (
            record["id"],
            record["name"],
            record["category"],
            record["price_label"],
            record["description"],
            record["image_url"],
            record["shopee_url"],
            record["tiktok_url"],
            is_active,
            now,
        ),
    )
    return record


_CSV_COL_ALIASES = {
    "name": "name",
    "nama": "name",
    "nama_produk": "name",
    "produk": "name",
    "category": "category",
    "kategori": "category",
    "price_label": "price_label",
    "harga": "price_label",
    "price": "price_label",
    "description": "description",
    "deskripsi": "description",
    "image_url": "image_url",
    "gambar": "image_url",
    "image": "image_url",
    "shopee_url": "shopee_url",
    "shopee": "shopee_url",
    "tiktok_url": "tiktok_url",
    "tiktok": "tiktok_url",
    "is_active": "is_active",
    "aktif": "is_active",
}


def import_products_from_csv(conn: sqlite3.Connection, csv_text: str) -> dict[str, Any]:
    """Parse CSV produk affiliate dan simpan baris yang valid ke database."""
    cleaned = csv_text.lstrip("\ufeff").strip()
    if not cleaned:
        return {"imported": 0, "skipped": 0, "errors": ["Isi CSV kosong."], "products": []}

    sample = "\n".join(cleaned.splitlines()[:5])
    delimiter = ";" if sample.count(";") > sample.count(",") else ","
    reader = csv.DictReader(io.StringIO(cleaned), delimiter=delimiter)
    if not reader.fieldnames:
        return {"imported": 0, "skipped": 0, "errors": ["Header CSV tidak ditemukan."], "products": []}

    imported: list[dict[str, Any]] = []
    errors: list[str] = []
    for row_num, raw_row in enumerate(reader, start=2):
        norm: dict[str, Any] = {}
        for k, v in raw_row.items():
            if not k:
                continue
            canonical = _CSV_COL_ALIASES.get(k.strip().lower().replace(" ", "_"))
            if canonical:
                norm[canonical] = (v or "").strip()

        if not any(norm.values()):
            continue

        if not norm.get("category"):
            norm["category"] = "Sepatu & Tas"
        if not norm.get("description"):
            norm["description"] = f"Rekomendasi perlengkapan pendakian {norm.get('name', '').strip()}."
        raw_active = str(norm.get("is_active", "1")).strip().lower()
        norm["is_active"] = raw_active not in {"0", "false", "no", "tidak", "nonaktif"}

        ok, err = validate_product_payload(norm)
        if not ok:
            errors.append(f"Baris {row_num}: {err}")
            continue
        imported.append(_insert_product_record(conn, norm))

    return {
        "imported": len(imported),
        "skipped": len(errors),
        "errors": errors,
        "products": imported,
    }


def _seed_initial_blogs(conn: sqlite3.Connection) -> None:
    now = datetime.now(timezone.utc).isoformat()
    posts = [
        {
            "id": "survival-stop-hipotermia",
            "title": "Panduan Bertahan Hidup di Gunung: Metode S.T.O.P & Penanganan Hipotermia",
            "category": "Survival",
            "mountain_name": "Umum",
            "author": "Tim Peta Gunung ID",
            "summary": "Langkah darurat saat tersesat di jalur atau menghadapi cuaca ekstrem dan hipotermia di atas ketinggian.",
            "content": (
                "1. Metode S.T.O.P saat Tersesat:\n"
                "- Stop: Berhenti segera begitu sadar jalur tidak jelas. Jangan panik.\n"
                "- Think: Ingat kembali tanda jalur terakhir dan cek sisa logistik.\n"
                "- Observe: Amati lingkungan sekitar, suara air, dan posisi GPS di peta offline.\n"
                "- Plan: Kembali ke titik aman terakhir atau bertahan sambil meniup peluit SOS (3 pendek, 3 panjang, 3 pendek).\n\n"
                "2. Penanganan Hipotermia:\n"
                "- Pindahkan korban ke dalam tenda/bivak terlindung angin.\n"
                "- Ganti seluruh pakaian basah dengan pakaian kering berlapis.\n"
                "- Berikan minuman hangat manis bila korban sadar penuh dan kompres hangat di leher/ketiak."
            ),
        },
        {
            "id": "info-basecamp-semeru-rinjani",
            "title": "Info Basecamp Populer: Ranu Pani (Semeru) & Sembalun (Rinjani)",
            "category": "Info Basecamp",
            "mountain_name": "Gunung Semeru & Rinjani",
            "author": "Tim Peta Gunung ID",
            "summary": "Lokasi registrasi resmi, ketinggian titik start, dan hal penting yang wajib disiapkan di basecamp.",
            "content": (
                "Basecamp Ranu Pani (Gunung Semeru - 2.100 mdpl):\n"
                "- Lokasi: Desa Ranu Pani, Lumajang, Jawa Timur (Koordinat: -8.0156, 112.9486).\n"
                "- Wajib booking online TNBTS, surat keterangan sehat, dan briefing keselamatan.\n\n"
                "Basecamp Sembalun Lawang (Gunung Rinjani - 1.156 mdpl):\n"
                "- Lokasi: Sembalun, Lombok Timur, NTB (Koordinat: -8.3672, 116.5331).\n"
                "- Check-in tiket e-Rinjani TNGR, cek logistik air karena jalur sabana cukup terik sebelum Pos 2."
            ),
        },
        {
            "id": "bivak-air-ams",
            "title": "Membuat Bivak Darurat, Mencari Air, dan Mengenali Gejala AMS",
            "category": "Survival",
            "mountain_name": "Umum",
            "author": "Tim Peta Gunung ID",
            "summary": "Teknik mendirikan shelter darurat dari ponco, memurnikan air gunung, serta tanda bahaya Acute Mountain Sickness.",
            "content": (
                "1. Bivak & Shelter Darurat:\n"
                "- Pilih lahan datar yang lebih tinggi dari dasar lembah dan jauh dari pohon mati.\n"
                "- Bentangkan ponco/flysheet miring agar air hujan mengalir, lalu buat parit kecil di sekelilingnya.\n\n"
                "2. Air Darurat:\n"
                "- Selalu saring air sungai/mata air lalu rebus mendidih minimal 1–3 menit.\n\n"
                "3. Penyakit Ketinggian (AMS):\n"
                "- Jika muncul pusing hebat, mual, atau sempoyongan di atas 2.500 mdpl, hentikan pendakian dan segera turun minimal 500 meter."
            ),
        },
        {
            "id": "etika-simaksi-gunung",
            "title": "Etika Pendakian, SIMAKSI & Cek Status Gunung Api Aktif",
            "category": "Info Gunung",
            "mountain_name": "Umum",
            "author": "Tim Peta Gunung ID",
            "summary": "Panduan registrasi resmi taman nasional, prinsip Leave No Trace, dan pemantauan aktivitas vulkanik.",
            "content": (
                "1. Registrasi Resmi (SIMAKSI):\n"
                "- Selalu lapor di basecamp saat naik dan turun agar tim SAR memiliki data akurat.\n\n"
                "2. Leave No Trace:\n"
                "- Bawa turun seluruh sampah plastik dan sisa logistik. Jangan memetik edelweiss.\n\n"
                "3. Status Gunung Api:\n"
                "- Sebelum mendaki gunung api aktif (Semeru, Kerinci, Marapi, Merapi, Dukono), cek status PVMBG / MAGMA ESDM dan patuhi radius aman."
            ),
        },
    ]

    for p in posts:
        conn.execute(
            """
            INSERT INTO blog_posts (
                id, title, category, mountain_name, author, summary,
                content, is_published, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, 1, ?, ?)
            """,
            (
                p["id"],
                p["title"],
                p["category"],
                p["mountain_name"],
                p["author"],
                p["summary"],
                p["content"],
                now,
                now,
            ),
        )
    _seed_open_blogs(conn)


def _seed_open_blogs(conn: sqlite3.Connection) -> None:
    seed_file = BASE_DIR / "open_blogs_seed.json"
    if not seed_file.exists():
        return
    now = datetime.now(timezone.utc).isoformat()
    try:
        posts = json.loads(seed_file.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return
    for p in posts:
        conn.execute(
            """
            INSERT OR IGNORE INTO blog_posts (
                id, title, category, mountain_name, author, summary,
                content, is_published, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, 1, ?, ?)
            """,
            (
                p["id"],
                p["title"],
                p["category"],
                p["mountain_name"],
                p["author"],
                p["summary"],
                p["content"],
                now,
                now,
            ),
        )


def _blog_row_to_dict(row: sqlite3.Row) -> dict[str, Any]:
    return {
        "id": row["id"],
        "title": row["title"],
        "category": row["category"],
        "mountain_name": row["mountain_name"],
        "author": row["author"],
        "summary": row["summary"],
        "content": row["content"],
        "image_url": row["image_url"] if "image_url" in row.keys() else "",
        "is_published": bool(row["is_published"]),
        "created_at": row["created_at"],
        "updated_at": row["updated_at"],
    }


def validate_blog_payload(payload: dict[str, Any]) -> tuple[bool, str]:
    """Validasi payload artikel/blog informasi gunung."""
    for field, label in [
        ("title", "Judul artikel"),
        ("category", "Kategori"),
        ("summary", "Ringkasan"),
        ("content", "Isi artikel"),
    ]:
        if not str(payload.get(field) or "").strip():
            return False, f"{label} wajib diisi."
    return True, ""


def _seed_initial_quotes(conn: sqlite3.Connection) -> None:
    now = datetime.now(timezone.utc).isoformat()
    quotes = [
        ("qt-1", "Bukan gunung yang kita taklukkan, melainkan diri kita sendiri.", "Edmund Hillary", "Filosofi Pendakian"),
        ("qt-2", "Jangan tinggalkan apa pun selain jejak kaki, jangan ambil apa pun selain foto, dan jangan bunuh apa pun selain waktu.", "Prinsip Leave No Trace", "Etika Alam"),
        ("qt-3", "Gunung selalu mengajarkan kerendahan hati: seberapa tinggi puncak yang kau gapai, kau tetap harus belajar cara turun dengan selamat.", "Catatan Pendaki Nusantara", "Refleksi"),
        ("qt-4", "Di antara sunyinya hutan dan dinginnya kabut puncak, kita belajar bersyukur atas hal-hal sederhana seperti air hangat dan langkah yang masih kuat.", "Jejak Rimba Indonesia", "Ketenangan"),
        ("qt-5", "Puncak hanyalah bonus; pulang ke rumah dengan selamat bersama seluruh rombongan adalah tujuan utama setiap pendakian.", "Etika Keselamatan Gunung", "Keselamatan"),
        ("qt-6", "Alam tidak pernah tergesa-gesa, namun segala sesuatu di dalamnya selalu selesai tepat pada waktunya.", "Lao Tzu", "Kearifan Alam"),
        ("qt-7", "Setiap langkah kecil di tanjakan terjal adalah bukti bahwa sabar selalu lebih kuat daripada lelah.", "Komunitas Pendaki ID", "Semangat"),
        ("qt-8", "Jagalah edelweiss tetap mekar di tempatnya, dan bawalah turun setiap lembar sampahmu agar generasi esok masih bisa mencintai gunung yang sama.", "Konservasi Gunung Indonesia", "Konservasi"),
    ]
    for qid, quote, author, tag in quotes:
        conn.execute(
            """
            INSERT INTO nature_quotes (id, quote, author, tag, is_active, created_at, updated_at)
            VALUES (?, ?, ?, ?, 1, ?, ?)
            """,
            (qid, quote, author, tag, now, now),
        )


def _quote_row_to_dict(row: sqlite3.Row) -> dict[str, Any]:
    return {
        "id": row["id"],
        "quote": row["quote"],
        "author": row["author"],
        "tag": row["tag"],
        "is_active": bool(row["is_active"]),
        "created_at": row["created_at"],
        "updated_at": row["updated_at"],
    }


def validate_quote_payload(payload: dict[str, Any]) -> tuple[bool, str]:
    if not str(payload.get("quote") or "").strip():
        return False, "Teks kata alam wajib diisi."
    if not str(payload.get("author") or "").strip():
        return False, "Penulis/sumber wajib diisi."
    return True, ""


def _seed_initial_survival(conn: sqlite3.Connection) -> None:
    now = datetime.now(timezone.utc).isoformat()
    guides = [
        (
            "stop-lost",
            "Metode S.T.O.P Saat Tersesat di Jalur",
            "Darurat & Survival",
            "background:#fee2e2; color:#991b1b;",
            "Langkah penyelamatan pertama ketika kehilangan tanda jalur atau terjebak kabut tebal agar tidak semakin tersesat.",
            [
                "Stop: Berhenti segera begitu sadar jalur tidak jelas. Jangan panik dan jangan menebak-nebak arah.",
                "Think: Tenangkan diri, ingat tanda jalur terakhir (pita, persimpangan, atau pos) dan cek sisa air/baterai.",
                "Observe: Amati sekitar, dengarkan suara air, dan cek posisi GPS di peta offline.",
                "Plan: Kembali ke titik aman terakhir jika jelas terlihat, atau bertahan sambil meniup peluit SOS (3 pendek, 3 panjang, 3 pendek).",
            ],
            [
                "Jangan turun menyusuri sungai secara acak karena sering berujung tebing atau air terjun curam.",
                "Jangan berpencar dari rombongan.",
            ],
        ),
        (
            "hipotermia",
            "Mengatasi Hipotermia di Gunung",
            "Darurat & Survival",
            "background:#dbeafe; color:#1e40af;",
            "Penanganan darurat saat suhu tubuh turun di bawah 35°C akibat hujan, pakaian basah, dan angin kencang.",
            [
                "Pindahkan korban ke tenda atau bivak yang terlindung dari angin dan hujan.",
                "Lepas seluruh pakaian basah dan ganti dengan pakaian kering berlapis.",
                "Masukkan korban ke dalam sleeping bag beralas matras agar tidak menyentuh tanah dingin.",
                "Berikan minuman hangat manis jika korban sadar penuh, serta kompres hangat di leher, ketiak, dan selangkangan.",
            ],
            ["Jangan menggosok tubuh korban dengan kasar atau memberi minuman beralkohol."],
        ),
        (
            "bivak-air",
            "Membuat Bivak Darurat & Memurnikan Air",
            "Darurat & Survival",
            "background:#ecfdf5; color:#047857;",
            "Cara membangun shelter sementara dari ponco/flysheet dan memastikan air gunung aman diminum.",
            [
                "Pilih lahan datar agak tinggi yang jauh dari dasar lembah, tebing rapuh, dan pohon mati.",
                "Bentangkan ponco/flysheet dengan kemiringan agar air hujan mengalir, lalu buat parit kecil di sekeliling alas.",
                "Saring air sungai/mata air menggunakan kain bersih lalu rebus hingga mendidih penuh minimal 1–3 menit.",
            ],
            ["Hindari mendirikan tenda atau bivak di bantaran sungai kering karena berisiko banjir bandang."],
        ),
        (
            "ams",
            "Penyakit Ketinggian (AMS)",
            "Darurat & Survival",
            "background:#fef3c7; color:#92400e;",
            "Mengenali gejala kekurangan oksigen di atas 2.500 mdpl dan tindakan cepat sebelum memburuk.",
            [
                "Jalan dengan ritme stabil (slow & steady) dan lakukan aklimatisasi di pos camp.",
                "Minum air cukup (3–4 liter/hari) dan konsumsi karbohidrat ringan.",
                "Jika muncul pusing, mual, atau sempoyongan, hentikan pendakian dan segera turun minimal 500 meter.",
            ],
            ["Jangan memaksakan naik lebih tinggi saat gejala AMS sudah muncul."],
        ),
        (
            "pasang-tenda-dome",
            "Cara Memasang Tenda Dome yang Benar & Tahan Badai",
            "Tips & Trik",
            "background:#ecfdf5; color:#047857;",
            "Panduan praktis mendirikan tenda dome double-layer agar kokoh menghadapi angin puncak dan anti bocor saat hujan.",
            [
                "Bersihkan area dari batu tajam dan ranting, lalu bentangkan footprint/alas dengan pintu membelakangi arah angin.",
                "Masukkan 2 frame utama menyilang (bentuk X) pada inner tenda dan kunci ujung frame ke pin di keempat sudut.",
                "Pasang pengait/klip inner ke rangka frame secara merata dari bawah ke atas hingga tenda berdiri tegak.",
                "Pasang outer rainfly dan pastikan ada celah ventilasi antara inner & outer agar embun kondensasi tidak menetes.",
                "Tancapkan pasak miring 45° menjauhi tenda di semua sudut, lalu kencangkan tali guyline agar air hujan langsung meluncur.",
            ],
            [
                "Jangan menekuk frame fiberglass terlalu paksa saat suhu dingin agar tidak retak.",
                "Buat parit kecil di sekeliling tenda saat hujan deras agar air tidak menggenang di bawah alas.",
            ],
        ),
        (
            "packing-carrier",
            "Teknik Packing Tas Carrier Nyaman & Anti Basah",
            "Tips & Trik",
            "background:#e0f2fe; color:#0369a1;",
            "Aturan distribusi beban agar punggung tidak cepat lelah dan seluruh barang tetap kering meski hujan deras.",
            [
                "Lapisi bagian dalam carrier dengan trash bag besar atau dry bag sebelum memasukkan barang.",
                "Bagian Bawah (Ringan): Sleeping bag, matras, dan pakaian tidur kering.",
                "Bagian Tengah (Berat, menempel punggung): Tenda, air minum, logistik masak, dan kompor.",
                "Bagian Atas / Top Lid (Cepat diakses): Jas hujan/ponco, headlamp, P3K, camilan, dan tisu.",
                "Kencangkan hip-belt di pinggul agar sekitar 70% beban bertumpu pada pinggul, bukan bahu.",
            ],
            ["Hindari menggantung barang berat di luar tas karena mengganggu keseimbangan di jalur sempit."],
        ),
    ]
    for sid, title, cat, bstyle, summary, steps, warnings in guides:
        conn.execute(
            """
            INSERT INTO survival_guides (
                id, title, category, badge_style, summary, steps_json, warnings_json,
                is_active, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, 1, ?, ?)
            """,
            (
                sid,
                title,
                cat,
                bstyle,
                summary,
                json.dumps(steps, ensure_ascii=False),
                json.dumps(warnings, ensure_ascii=False),
                now,
                now,
            ),
        )


def _survival_row_to_dict(row: sqlite3.Row) -> dict[str, Any]:
    keys = row.keys()
    return {
        "id": row["id"],
        "title": row["title"],
        "category": row["category"],
        "badgeStyle": row["badge_style"] or "background:#ecfdf5; color:#047857;",
        "summary": row["summary"],
        "steps": json.loads(row["steps_json"]),
        "warnings": json.loads(row["warnings_json"]),
        "youtube_url": row["youtube_url"] if "youtube_url" in keys else "",
        "visuals": json.loads(row["visuals_json"]) if "visuals_json" in keys and row["visuals_json"] else [],
        "is_active": bool(row["is_active"]),
        "created_at": row["created_at"],
        "updated_at": row["updated_at"],
    }


def validate_survival_payload(payload: dict[str, Any]) -> tuple[bool, str]:
    if not str(payload.get("title") or "").strip():
        return False, "Judul panduan wajib diisi."
    if not str(payload.get("summary") or "").strip():
        return False, "Ringkasan panduan wajib diisi."
    steps = payload.get("steps")
    if not isinstance(steps, list) or not [str(s).strip() for s in steps if str(s).strip()]:
        return False, "Minimal isi 1 langkah panduan."
    return True, ""


ADMIN_TOKENS: dict[str, float] = {}
ADMIN_TOKEN_TTL_SECONDS = 60 * 60 * 12  # 12 jam
_WEATHER_CACHE: dict[str, Any] = {"ts": 0.0, "items": []}
_WEATHER_CACHE_TTL = 900  # 15 menit


def _fetch_open_meteo_summary(db_path: Path) -> list[dict[str, Any]]:
    now = time.time()
    if _WEATHER_CACHE["items"] and (now - float(_WEATHER_CACHE["ts"])) < _WEATHER_CACHE_TTL:
        return _WEATHER_CACHE["items"]

    with open_db(db_path) as conn:
        conn.row_factory = sqlite3.Row
        rows = conn.execute(
            """
            SELECT id, mountain_name, province, elevation_mdpl, posts_json
            FROM hiking_maps
            WHERE is_approved = 1
            ORDER BY download_count DESC, elevation_mdpl DESC
            LIMIT 6
            """
        ).fetchall()

    targets: list[dict[str, Any]] = []
    for r in rows:
        posts = json.loads(r["posts_json"] or "[]")
        summit = next((p for p in posts if p.get("type") == "summit"), None) or (posts[-1] if posts else {})
        lat = float(summit.get("latitude") or -7.5)
        lng = float(summit.get("longitude") or 110.0)
        elev = int(r["elevation_mdpl"] or summit.get("elevationMdpl") or 2000)
        targets.append({
            "id": r["id"],
            "mountain_name": r["mountain_name"],
            "province": r["province"],
            "elevation_mdpl": elev,
            "lat": round(lat, 4),
            "lng": round(lng, 4),
        })

    if not targets:
        return []

    lats = ",".join(str(t["lat"]) for t in targets)
    lngs = ",".join(str(t["lng"]) for t in targets)
    elevs = ",".join(str(t["elevation_mdpl"]) for t in targets)
    url = (
        f"https://api.open-meteo.com/v1/forecast"
        f"?latitude={lats}&longitude={lngs}&elevation={elevs}"
        f"&current=temperature_2m,apparent_temperature,relative_humidity_2m,wind_speed_10m,weather_code,precipitation"
        f"&timezone=Asia%2FJakarta"
    )
    req = urllib.request.Request(url, headers={"User-Agent": "SatuElevasi-Weather/1.0"})
    with urllib.request.urlopen(req, timeout=10) as resp:
        payload = json.loads(resp.read().decode("utf-8", errors="replace"))

    entries = payload if isinstance(payload, list) else [payload]
    items: list[dict[str, Any]] = []
    for t, w in zip(targets, entries):
        cur = w.get("current", {})
        items.append({
            **t,
            "temp_c": cur.get("temperature_2m"),
            "feels_like_c": cur.get("apparent_temperature"),
            "humidity": cur.get("relative_humidity_2m"),
            "wind_kmh": cur.get("wind_speed_10m"),
            "precip_mm": cur.get("precipitation", 0),
            "weather_code": cur.get("weather_code", 0),
            "observed_at": cur.get("time", ""),
        })

    _WEATHER_CACHE["ts"] = now
    _WEATHER_CACHE["items"] = items
    return items


_NEWS_CACHE: dict[str, Any] = {"ts": 0.0, "items": []}
_NEWS_CACHE_TTL = 1800  # 30 menit


def _fetch_hiking_news_rss(limit: int = 6) -> list[dict[str, str]]:
    """Fetch and cache Indonesian hiking news items from Google News RSS."""
    import xml.etree.ElementTree as ET
    from email.utils import parsedate_to_datetime

    now = time.time()
    if _NEWS_CACHE["items"] and (now - float(_NEWS_CACHE["ts"])) < _NEWS_CACHE_TTL:
        return _NEWS_CACHE["items"][:limit]

    url = (
        "https://news.google.com/rss/search"
        "?q=pendakian+gunung+indonesia+OR+jalur+pendakian+gunung"
        "&hl=id&gl=ID&ceid=ID:id"
    )
    req = urllib.request.Request(url, headers={"User-Agent": "SatuElevasi-News/1.0"})
    with urllib.request.urlopen(req, timeout=10) as resp:
        xml_bytes = resp.read()

    root = ET.fromstring(xml_bytes)
    items: list[dict[str, str]] = []
    for node in root.findall("./channel/item")[:12]:
        raw_title = (node.findtext("title") or "").strip()
        link = (node.findtext("link") or "").strip()
        pub_raw = (node.findtext("pubDate") or "").strip()
        source = (node.findtext("source") or "Berita").strip()
        if not raw_title or not link:
            continue
        suffix = f" - {source}"
        title = raw_title[:-len(suffix)].strip() if raw_title.endswith(suffix) else raw_title
        pub_fmt = pub_raw
        if pub_raw:
            try:
                pub_fmt = parsedate_to_datetime(pub_raw).strftime("%d %b %Y")
            except Exception:
                pub_fmt = pub_raw[:16]
        items.append({
            "title": title,
            "link": link,
            "source": source,
            "published_at": pub_fmt,
        })

    _NEWS_CACHE["ts"] = now
    _NEWS_CACHE["items"] = items
    return items[:limit]


def get_admin_email() -> str:
    return os.environ.get("ADMIN_EMAIL", "")


def get_admin_password(db_path: Path | None = None) -> str:
    if _is_mysql_enabled() or (db_path and db_path.exists()):
        try:
            with open_db(db_path or DEFAULT_DB_PATH) as conn:
                row = conn.execute(
                    "SELECT `value` FROM site_settings WHERE `key` = 'admin_password_override'"
                ).fetchone()
                if row and str(row[0]).strip():
                    return str(row[0])
        except Exception:
            pass
    return os.environ.get("ADMIN_PASSWORD", "")


def _log_admin_action(conn: sqlite3.Connection, action: str, detail: str) -> None:
    now = datetime.now(timezone.utc).isoformat()
    conn.execute(
        "INSERT INTO admin_audit_logs (action, detail, created_at) VALUES (?, ?, ?)",
        (action.strip(), detail.strip(), now),
    )


def _seed_initial_quiz(conn: sqlite3.Connection) -> None:
    quiz_file = STATIC_DIR / "kuis_bank.json"
    if not quiz_file.exists():
        return
    try:
        items = json.loads(quiz_file.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return
    now = datetime.now(timezone.utc).isoformat()
    for idx, item in enumerate(items, start=1):
        qid = f"qz-{idx:03d}"
        opts = item.get("opts") or []
        if len(opts) < 2:
            continue
        conn.execute(
            """
            INSERT OR IGNORE INTO quiz_questions (id, cat, q, opts_json, ans, is_active, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, 1, ?, ?)
            """,
            (
                qid,
                str(item.get("cat") or "Pengetahuan Gunung").strip(),
                str(item.get("q") or "").strip(),
                json.dumps([str(o) for o in opts], ensure_ascii=False),
                int(item.get("ans") or 0),
                now,
                now,
            ),
        )


def _quiz_row_to_dict(row: sqlite3.Row) -> dict[str, Any]:
    return {
        "id": row["id"],
        "cat": row["cat"],
        "q": row["q"],
        "opts": json.loads(row["opts_json"]),
        "ans": int(row["ans"]),
        "is_active": bool(row["is_active"]),
        "created_at": row["created_at"],
        "updated_at": row["updated_at"],
    }


def validate_quiz_payload(payload: dict[str, Any]) -> tuple[bool, str]:
    if not str(payload.get("q") or "").strip():
        return False, "Pertanyaan kuis wajib diisi."
    opts = payload.get("opts")
    if not isinstance(opts, list) or len([str(o).strip() for o in opts if str(o).strip()]) < 2:
        return False, "Minimal isi 2 pilihan jawaban."
    try:
        ans = int(payload.get("ans", 0))
    except (TypeError, ValueError):
        return False, "Indeks jawaban benar tidak valid."
    if ans < 0 or ans >= len(opts):
        return False, "Indeks jawaban benar di luar jumlah pilihan."
    return True, ""


def _get_site_config(conn: _DbConn) -> dict[str, Any]:
    rows = conn.execute("SELECT `key`, `value` FROM site_settings").fetchall()
    kv = {r[0]: r[1] for r in rows}
    legal_raw = kv.get("legal_pages_json", "")
    legal_pages = {}
    if legal_raw:
        try:
            parsed = json.loads(legal_raw)
            if isinstance(parsed, dict):
                legal_pages = parsed
        except json.JSONDecodeError:
            legal_pages = {}
    poster_raw = kv.get("poster_config_json", "")
    poster_config: dict[str, Any] = {
        "brand_badge": "SATU ELEVASI",
        "domain_text": "satuelevasi.id",
        "cta_text": "Cek Jalur, SIMAKSI & Peta Offline",
        "default_theme": "malam",
        "show_stars": True,
        "show_mountains": True,
    }
    if poster_raw:
        try:
            parsed_poster = json.loads(poster_raw)
            if isinstance(parsed_poster, dict):
                poster_config.update(parsed_poster)
        except json.JSONDecodeError:
            pass
    info_raw = kv.get("info_board_json", "")
    info_board: dict[str, Any] = {
        "enabled": True,
        "badge": "Peringatan Resmi",
        "card1_tag": "IMBAUAN KESELAMATAN",
        "card1_title": "STOP PENDAKIAN ILEGAL!",
        "card1_body": "Dilarang keras mendaki melalui jalur tikus atau menerobos penutupan resmi. Selalu gunakan SIMAKSI resmi, lapor di basecamp, dan patuhi kuota serta batas aman pengelola gunung.",
        "card2_tag": "INFO DARURAT • GUNUNG SEMERU",
        "card2_title": "3 Pendaki Ilegal Semeru Dilaporkan Hilang Kontak",
        "card2_body": "Dilaporkan 3 pendaki ilegal di Gunung Semeru hilang kontak. Mendaki tanpa izin resmi menyulitkan pelacakan dan evakuasi tim SAR. Pastikan pendakian selalu terdata resmi & catat nomor darurat BASARNAS 115 / 112.",
        "show_news": True,
    }
    if info_raw:
        try:
            parsed_info = json.loads(info_raw)
            if isinstance(parsed_info, dict):
                info_board.update(parsed_info)
        except json.JSONDecodeError:
            pass
    return {
        "require_map_moderation": kv.get("require_map_moderation", "0") == "1",
        "legal_pages": legal_pages,
        "poster_config": poster_config,
        "info_board": info_board,
    }


def _get_adsense_config(conn: _DbConn) -> dict[str, Any]:
    rows = conn.execute(
        "SELECT `key`, `value` FROM site_settings WHERE `key` LIKE 'adsense_%'"
    ).fetchall()
    kv = {r[0]: r[1] for r in rows}
    client_id = kv.get("adsense_client_id") or os.environ.get("ADSENSE_CLIENT_ID", "")
    return {
        "enabled": kv.get("adsense_enabled", "1" if client_id else "0") == "1",
        "client_id": client_id.strip(),
        "slot_home": kv.get("adsense_slot_home", "").strip(),
        "slot_mountain": kv.get("adsense_slot_mountain", "").strip(),
        "slot_article": kv.get("adsense_slot_article", "").strip(),
    }


def issue_admin_token() -> str:
    token = secrets.token_urlsafe(32)
    ADMIN_TOKENS[token] = time.time() + ADMIN_TOKEN_TTL_SECONDS
    return token


def is_valid_admin_token(auth_header: str) -> bool:
    if not auth_header.startswith("Bearer "):
        return False
    token = auth_header[7:].strip()
    expiry = ADMIN_TOKENS.get(token)
    if expiry is None:
        return False
    if time.time() > expiry:
        ADMIN_TOKENS.pop(token, None)
        return False
    return True


def _row_to_dict(row: sqlite3.Row) -> dict[str, Any]:
    keys = row.keys()
    return {
        "id": row["id"],
        "mountain_name": row["mountain_name"],
        "province": row["province"],
        "island": row["island"],
        "elevation_mdpl": row["elevation_mdpl"],
        "trail_name": row["trail_name"],
        "difficulty": row["difficulty"],
        "trail_status": row["trail_status"] if "trail_status" in keys else "Buka",
        "simaksi_info": row["simaksi_info"] if "simaksi_info" in keys else "Registrasi Basecamp",
        "image_url": row["image_url"] if "image_url" in keys else "",
        "is_approved": bool(row["is_approved"]) if "is_approved" in keys else True,
        "uploader_name": row["uploader_name"],
        "description": row["description"],
        "posts": json.loads(row["posts_json"]),
        "download_count": row["download_count"],
        "created_at": row["created_at"],
    }


def validate_map_payload(payload: dict[str, Any]) -> tuple[bool, str]:
    """Validasi payload upload peta pendakian."""
    required = ["mountain_name", "province", "trail_name", "posts"]
    for field in required:
        if not payload.get(field):
            return False, f"Field '{field}' wajib diisi."

    posts = payload["posts"]
    if not isinstance(posts, list) or len(posts) < 2:
        return False, "Minimal harus ada 2 titik koordinat pos (mis. Basecamp & Puncak)."

    for idx, post in enumerate(posts, start=1):
        if not isinstance(post, dict):
            return False, f"Format pos ke-{idx} tidak valid."
        if not post.get("name"):
            return False, f"Nama pos ke-{idx} wajib diisi."
        try:
            lat = float(post["latitude"])
            lng = float(post["longitude"])
        except (KeyError, TypeError, ValueError):
            return False, f"Koordinat pos ke-{idx} harus berupa angka."
        if not (-90.0 <= lat <= 90.0 and -180.0 <= lng <= 180.0):
            return False, f"Koordinat pos ke-{idx} di luar rentang bumi yang valid."

    return True, ""


def fetch_osm_trails_for_map(map_data: dict[str, Any]) -> list[list[list[float]]]:
    """Ambil jalur setapak asli (berkelok) dari OpenStreetMap Overpass API."""
    posts = map_data.get("posts") or []
    if not posts:
        return []
    lats = [float(p["latitude"]) for p in posts]
    lngs = [float(p["longitude"]) for p in posts]
    pad = 0.025
    south, north = min(lats) - pad, max(lats) + pad
    west, east = min(lngs) - pad, max(lngs) + pad

    query = (
        f"[out:json][timeout:15];"
        f'(way["highway"~"path|footway|track"]({south:.5f},{west:.5f},{north:.5f},{east:.5f}););'
        f"out geom 80;"
    )
    url = "https://overpass-api.de/api/interpreter?data=" + urllib.parse.quote(query)
    req = urllib.request.Request(
        url, headers={"User-Agent": "PetaGunungIndonesia/1.0"}
    )
    with urllib.request.urlopen(req, timeout=18) as resp:
        data = json.loads(resp.read().decode("utf-8"))

    polylines: list[list[list[float]]] = []
    for el in data.get("elements", []):
        geom = el.get("geometry") or []
        if len(geom) >= 2:
            polylines.append(
                [[round(float(pt["lat"]), 6), round(float(pt["lon"]), 6)] for pt in geom]
            )
    return polylines


def export_gpx(
    map_data: dict[str, Any],
    osm_polylines: list[list[list[float]]] | None = None,
) -> str:
    """Konversi peta pendakian menjadi file GPX (waypoints + track)."""
    name = html.escape(f"{map_data['mountain_name']} - {map_data['trail_name']}")
    wpts = []
    trkpts = []
    for post in map_data["posts"]:
        lat = float(post["latitude"])
        lng = float(post["longitude"])
        ele = int(post.get("elevationMdpl") or 0)
        pname = html.escape(str(post["name"]))
        desc = html.escape(str(post.get("notes") or ""))
        wpts.append(
            f'  <wpt lat="{lat}" lon="{lng}">\n'
            f"    <ele>{ele}</ele>\n"
            f"    <name>{pname}</name>\n"
            f"    <desc>{desc}</desc>\n"
            f"  </wpt>"
        )
        trkpts.append(
            f'      <trkpt lat="{lat}" lon="{lng}"><ele>{ele}</ele></trkpt>'
        )

    osm_tracks = ""
    if osm_polylines:
        segs = []
        for line in osm_polylines[:60]:
            pts = "\n".join(
                f'      <trkpt lat="{pt[0]}" lon="{pt[1]}"></trkpt>'
                for pt in line
            )
            segs.append(f"    <trkseg>\n{pts}\n    </trkseg>")
        osm_tracks = (
            "\n  <trk>\n"
            f"    <name>{name} (Jalur Asli OpenStreetMap)</name>\n"
            + "\n".join(segs)
            + "\n  </trk>"
        )

    return (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<gpx version="1.1" creator="Satu Elevasi" '
        'xmlns="http://www.topografix.com/GPX/1/1">\n'
        f"  <metadata><name>{name}</name></metadata>\n"
        + "\n".join(wpts)
        + "\n  <trk>\n"
        f"    <name>{name}</name>\n"
        "    <trkseg>\n"
        + "\n".join(trkpts)
        + "\n    </trkseg>\n"
        "  </trk>"
        + osm_tracks
        + "\n</gpx>\n"
    )


def export_geojson(map_data: dict[str, Any]) -> str:
    """Konversi peta pendakian menjadi GeoJSON FeatureCollection."""
    features: list[dict[str, Any]] = []
    coords = []
    for post in map_data["posts"]:
        lat = float(post["latitude"])
        lng = float(post["longitude"])
        coords.append([lng, lat])
        features.append(
            {
                "type": "Feature",
                "geometry": {"type": "Point", "coordinates": [lng, lat]},
                "properties": {
                    "name": post["name"],
                    "elevation_mdpl": post.get("elevationMdpl", 0),
                    "type": post.get("type", "pos"),
                    "notes": post.get("notes", ""),
                },
            }
        )

    if len(coords) >= 2:
        features.append(
            {
                "type": "Feature",
                "geometry": {"type": "LineString", "coordinates": coords},
                "properties": {
                    "mountain_name": map_data["mountain_name"],
                    "trail_name": map_data["trail_name"],
                    "difficulty": map_data["difficulty"],
                },
            }
        )

    return json.dumps(
        {"type": "FeatureCollection", "features": features},
        ensure_ascii=False,
        indent=2,
    )


def _safe_filename(text: str) -> str:
    slug = re.sub(r"[^a-zA-Z0-9_-]+", "-", text.strip().lower()).strip("-")
    return slug or "peta-pendakian"


class HikingMapsHandler(BaseHTTPRequestHandler):
    """HTTP Request Handler untuk portal web & API peta pendakian."""

    db_path: Path = DEFAULT_DB_PATH

    def log_message(self, format: str, *args: Any) -> None:
        # Ringkas agar log tetap bersih
        return

    def _send_cors_headers(self) -> None:
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, PUT, DELETE, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type, Authorization")

    def _write_body(self, data: bytes) -> None:
        if not getattr(self, "_head_only", False):
            self.wfile.write(data)

    def _send_compressed(
        self,
        status: int,
        content_type: str,
        raw_bytes: bytes,
        cache_control: str = "",
    ) -> None:
        accept_enc = (self.headers.get("Accept-Encoding") or "").lower()
        use_gzip = "gzip" in accept_enc and len(raw_bytes) > 1024
        body = gzip.compress(raw_bytes, compresslevel=6) if use_gzip else raw_bytes
        self.send_response(status)
        self._send_cors_headers()
        self.send_header("Content-Type", content_type)
        if cache_control:
            self.send_header("Cache-Control", cache_control)
        if use_gzip:
            self.send_header("Content-Encoding", "gzip")
            self.send_header("Vary", "Accept-Encoding")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self._write_body(body)

    def _send_json(self, status: int, data: Any) -> None:
        def _json_default(obj: Any) -> Any:
            if hasattr(obj, "as_tuple"):  # decimal.Decimal dari MySQL SUM()
                return int(obj) if obj == int(obj) else float(obj)
            return str(obj)

        body = json.dumps(data, ensure_ascii=False, default=_json_default).encode("utf-8")
        self.send_response(status)
        self._send_cors_headers()
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self._write_body(body)

    def _send_file(self, filename: str, content_type: str, content: str) -> None:
        body = content.encode("utf-8")
        self.send_response(HTTPStatus.OK)
        self._send_cors_headers()
        self.send_header("Content-Type", content_type)
        self.send_header(
            "Content-Disposition", f'attachment; filename="{filename}"'
        )
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self._write_body(body)

    def _base_url(self) -> str:
        proto = (self.headers.get("X-Forwarded-Proto") or "http").split(",")[0].strip()
        host = (self.headers.get("Host") or "localhost:8080").strip()
        return f"{proto}://{host}"

    def _inject_seo_meta(self, html_text: str, path: str) -> str:
        base = self._base_url()
        title = "Satu Elevasi — Direktori Jalur, Status, Basecamp & SIMAKSI"
        desc = (
            "Direktori jalur pendakian gunung di Indonesia: cek status buka/tutup jalur, "
            "biaya SIMAKSI, lokasi basecamp, unduh peta GPX offline, serta panduan survival & perlengkapan."
        )
        canonical = f"{base}/"
        og_type = "website"
        og_image = f"{base}/static/images/logo.jpeg"
        robots_content = "noindex, nofollow" if path == "/admin" else "index, follow"
        ssr_html = ""
        json_ld: dict[str, Any] = {
            "@context": "https://schema.org",
            "@graph": [
                {
                    "@type": "WebSite",
                    "name": "Satu Elevasi",
                    "url": f"{base}/",
                    "description": desc,
                    "inLanguage": "id-ID",
                }
            ],
        }

        with open_db(self.db_path) as conn:
            conn.row_factory = sqlite3.Row
            if path.startswith("/gunung/"):
                mid = urllib.parse.unquote(path[len("/gunung/"):]).strip("/")
                row = conn.execute("SELECT * FROM hiking_maps WHERE id = ?", (mid,)).fetchone()
                if row:
                    m = _row_to_dict(row)
                    title = f"Info Jalur & SIMAKSI {m['mountain_name']} ({m['trail_name']}) — Satu Elevasi"
                    desc = (
                        f"Status {m['trail_status']} • {m['elevation_mdpl']} mdpl • {m['province']}, {m['island']}. "
                        f"SIMAKSI: {m['simaksi_info']}. {m['description']}"
                    )[:160]
                    canonical = f"{base}/gunung/{urllib.parse.quote(m['id'])}"
                    attraction: dict[str, Any] = {
                        "@context": "https://schema.org",
                        "@type": "TouristAttraction",
                        "name": f"{m['mountain_name']} ({m['trail_name']})",
                        "description": desc,
                        "url": canonical,
                        "address": {
                            "@type": "PostalAddress",
                            "addressRegion": m["province"],
                            "addressCountry": "ID",
                        },
                    }
                    posts = m.get("posts") or []
                    if posts:
                        attraction["geo"] = {
                            "@type": "GeoCoordinates",
                            "latitude": posts[0]["latitude"],
                            "longitude": posts[0]["longitude"],
                        }
                    s_lat = posts[-1]["latitude"] if posts else m["latitude"]
                    s_lng = posts[-1]["longitude"] if posts else m["longitude"]
                    faq_schema = {
                        "@type": "FAQPage",
                        "mainEntity": [
                            {
                                "@type": "Question",
                                "name": f"Apa itu file GPX jalur pendakian {m['mountain_name']}?",
                                "acceptedAnswer": {
                                    "@type": "Answer",
                                    "text": f"File GPX menyimpan garis jalur dan titik pos penting {m['mountain_name']} agar dapat dibuka di aplikasi peta offline HP tanpa sinyal seluler.",
                                },
                            },
                            {
                                "@type": "Question",
                                "name": f"Bagaimana memakai GPX {m['mountain_name']} tanpa sinyal?",
                                "acceptedAnswer": {
                                    "@type": "Answer",
                                    "text": f"Unduh file GPX/GeoJSON dari Satu Elevasi, buka dengan Organic Maps atau OsmAnd, lalu unduh peta offline wilayah {m['province']} sebelum berangkat.",
                                },
                            },
                            {
                                "@type": "Question",
                                "name": f"Berapa ketinggian dan di mana koordinat puncak {m['mountain_name']}?",
                                "acceptedAnswer": {
                                    "@type": "Answer",
                                    "text": f"Puncak {m['mountain_name']} berada pada ketinggian {m['elevation_mdpl']} mdpl di koordinat {s_lat}, {s_lng} ({m['province']}, {m['island']}).",
                                },
                            },
                            {
                                "@type": "Question",
                                "name": f"Bagaimana status jalur dan SIMAKSI {m['mountain_name']}?",
                                "acceptedAnswer": {
                                    "@type": "Answer",
                                    "text": f"Status jalur tercatat {m['trail_status']} dengan ketentuan SIMAKSI: {m['simaksi_info']}.",
                                },
                            },
                        ],
                    }
                    breadcrumb = {
                        "@type": "BreadcrumbList",
                        "itemListElement": [
                            {"@type": "ListItem", "position": 1, "name": "Beranda", "item": f"{base}/"},
                            {"@type": "ListItem", "position": 2, "name": m["island"], "item": f"{base}/"},
                            {"@type": "ListItem", "position": 3, "name": m["mountain_name"], "item": canonical},
                        ],
                    }
                    attraction_node = dict(attraction)
                    attraction_node.pop("@context", None)
                    json_ld = {
                        "@context": "https://schema.org",
                        "@graph": [attraction_node, faq_schema, breadcrumb],
                    }
                    pos_items = "".join(
                        f"<li>{html.escape(str(p.get('name', '')))} ({int(p.get('elevationMdpl') or 0)} mdpl)</li>"
                        for p in posts[:20]
                    )
                    ssr_html = (
                        f'<article id="ssrPrerender" style="max-width:900px;margin:20px auto;padding:0 20px;">'
                        f"<h1>{html.escape(m['mountain_name'])} — {html.escape(m['trail_name'])}</h1>"
                        f"<p>Status: {html.escape(m['trail_status'])} | Ketinggian: {m['elevation_mdpl']} mdpl | "
                        f"{html.escape(m['province'])}, {html.escape(m['island'])} | SIMAKSI: {html.escape(m['simaksi_info'])}</p>"
                        f"<p>{html.escape(m['description'])}</p>"
                        f"{'<ul>' + pos_items + '</ul>' if pos_items else ''}"
                        f"</article>"
                    )
            elif path.startswith("/artikel/"):
                bid = urllib.parse.unquote(path[len("/artikel/"):]).strip("/")
                row = conn.execute(
                    "SELECT * FROM blog_posts WHERE id = ? AND is_published = 1", (bid,)
                ).fetchone()
                if row:
                    b = _blog_row_to_dict(row)
                    title = f"{b['title']} — Satu Elevasi"
                    desc = b["summary"][:160]
                    canonical = f"{base}/artikel/{urllib.parse.quote(b['id'])}"
                    og_type = "article"
                    img_url = str(b.get("image_url") or "").strip()
                    if img_url:
                        og_image = img_url if img_url.startswith("http") else f"{base}{img_url if img_url.startswith('/') else '/' + img_url}"
                    json_ld = {
                        "@context": "https://schema.org",
                        "@type": "Article",
                        "headline": b["title"],
                        "description": desc,
                        "image": og_image,
                        "articleSection": b["category"],
                        "author": {"@type": "Person", "name": b["author"]},
                        "datePublished": b["created_at"],
                        "dateModified": b["updated_at"],
                        "mainEntityOfPage": canonical,
                    }
                    clean_body = re.sub(r"<[^>]+>", " ", str(b.get("content") or ""))
                    ssr_html = (
                        f'<article id="ssrPrerender" style="max-width:900px;margin:20px auto;padding:0 20px;">'
                        f"<h1>{html.escape(b['title'])}</h1>"
                        f"<p>{html.escape(b['category'])} • {html.escape(b['mountain_name'])} • Oleh {html.escape(b['author'])}</p>"
                        f"<p><strong>{html.escape(b['summary'])}</strong></p>"
                        f"<p>{html.escape(clean_body[:1500])}</p>"
                        f"</article>"
                    )
            elif path.startswith("/survival/"):
                sid = urllib.parse.unquote(path[len("/survival/"):]).strip("/")
                row = conn.execute(
                    "SELECT * FROM survival_guides WHERE id = ? AND is_active = 1", (sid,)
                ).fetchone()
                if row:
                    sv = _survival_row_to_dict(row)
                    title = f"{sv['title']} — Panduan Survival Satu Elevasi"
                    desc = sv["summary"][:160]
                    canonical = f"{base}/survival/{urllib.parse.quote(sv['id'])}"
                    og_type = "article"
                    steps_li = "".join(f"<li>{html.escape(str(s))}</li>" for s in sv.get("steps", []))
                    ssr_html = (
                        f'<article id="ssrPrerender" style="max-width:900px;margin:20px auto;padding:0 20px;">'
                        f"<h1>{html.escape(sv['title'])}</h1>"
                        f"<p>{html.escape(sv['summary'])}</p>"
                        f"<ol>{steps_li}</ol>"
                        f"</article>"
                    )
            elif path in {"/artikel", "/survival", "/kata-alam", "/toko", "/tentang", "/privasi", "/kontak", "/disclaimer", "/kuis-anak-gunung"}:
                legal_meta = {
                    "/artikel": (
                        "Artikel & Info Gunung Indonesia — Satu Elevasi",
                        "Kumpulan artikel pendakian, info basecamp, tips survival, dan panduan jalur gunung Indonesia.",
                    ),
                    "/survival": (
                        "Panduan Survival & Keselamatan Gunung — Satu Elevasi",
                        "Prosedur darurat metode S.T.O.P, penanganan hipotermia, bivak darurat, dan teknik pendakian aman.",
                    ),
                    "/kata-alam": (
                        "Kata-Kata Alam & Filosofi Pendakian — Satu Elevasi",
                        "Kumpulan kutipan alam inspiratif untuk pendaki Indonesia, siap disalin atau dijadikan poster IG Story.",
                    ),
                    "/toko": (
                        "Toko & Rekomendasi Gear Pendakian — Satu Elevasi",
                        "Rekomendasi perlengkapan gunung pilihan: carrier, tenda dome, jaket waterproof, kompor, dan headlamp.",
                    ),
                    "/tentang": (
                        "Tentang Kami — Satu Elevasi",
                        "Tentang Satu Elevasi: direktori jalur pendakian gunung Indonesia, koordinat basecamp, info SIMAKSI, peta GPX offline, dan panduan keselamatan.",
                    ),
                    "/privasi": (
                        "Kebijakan Privasi — Satu Elevasi",
                        "Kebijakan privasi Satu Elevasi terkait penggunaan cookie, Google AdSense, data log standar, dan tautan eksternal affiliate.",
                    ),
                    "/kontak": (
                        "Kontak Resmi — Satu Elevasi",
                        "Hubungi tim Satu Elevasi untuk koreksi data jalur gunung, kerja sama, atau pertanyaan seputar layanan melalui fajarw935@gmail.com.",
                    ),
                    "/disclaimer": (
                        "Disclaimer & Ketentuan — Satu Elevasi",
                        "Penafian keselamatan pendakian, akurasi koordinat GPX, kepatuhan SIMAKSI, dan pengungkapan tautan affiliate Satu Elevasi.",
                    ),
                    "/kuis-anak-gunung": (
                        "Kuis: Seberapa Anak Gunung Kamu? — Satu Elevasi",
                        "Uji pengetahuanmu tentang gunung Indonesia dalam 10 pertanyaan acak dan unduh piagam resmi lengkap dengan kode pelaksanaan kuis.",
                    ),
                }
                title, desc = legal_meta[path]
                canonical = f"{base}{path}"
            else:
                prods = conn.execute(
                    "SELECT name, price_label, description, shopee_url, tiktok_url FROM outdoor_products WHERE is_active = 1 ORDER BY created_at DESC LIMIT 8"
                ).fetchall()
                if prods:
                    json_ld["@graph"].append(
                        {
                            "@type": "ItemList",
                            "name": "Rekomendasi Perlengkapan Pendakian",
                            "itemListElement": [
                                {
                                    "@type": "ListItem",
                                    "position": idx,
                                    "item": {
                                        "@type": "Product",
                                        "name": p["name"],
                                        "description": p["description"],
                                        "url": p["tiktok_url"] or p["shopee_url"] or canonical,
                                    },
                                }
                                for idx, p in enumerate(prods, start=1)
                            ],
                        }
                    )

        e_title = html.escape(title, quote=True)
        e_desc = html.escape(desc, quote=True)
        e_canon = html.escape(canonical, quote=True)
        ld_json = json.dumps(json_ld, ensure_ascii=False).replace("</", "<\\/")

        adsense_head = ""
        with open_db(self.db_path) as conn:
            ads_cfg = _get_adsense_config(conn)
        cid = ads_cfg["client_id"]
        if ads_cfg["enabled"] and cid.startswith("ca-pub-"):
            e_cid = html.escape(cid, quote=True)
            adsense_head = (
                f'\n  <meta name="google-adsense-account" content="{e_cid}" />'
                f'\n  <script async src="https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js?client={e_cid}" crossorigin="anonymous"></script>'
            )

        seo_block = (
            f"<!-- SEO_META_START -->\n"
            f"  <title>{e_title}</title>\n"
            f'  <meta name="description" content="{e_desc}" />\n'
            f'  <meta name="robots" content="{robots_content}" />\n'
            f'  <link rel="canonical" href="{e_canon}" />\n'
            f'  <meta property="og:type" content="{og_type}" />\n'
            f'  <meta property="og:site_name" content="Satu Elevasi" />\n'
            f'  <meta property="og:title" content="{e_title}" />\n'
            f'  <meta property="og:description" content="{e_desc}" />\n'
            f'  <meta property="og:url" content="{e_canon}" />\n'
            f'  <meta property="og:image" content="{html.escape(og_image, quote=True)}" />\n'
            f'  <meta property="og:locale" content="id_ID" />\n'
            f'  <meta name="twitter:card" content="summary_large_image" />\n'
            f'  <meta name="twitter:title" content="{e_title}" />\n'
            f'  <meta name="twitter:description" content="{e_desc}" />\n'
            f'  <meta name="twitter:image" content="{html.escape(og_image, quote=True)}" />\n'
            f'  <script type="application/ld+json" id="seoJsonLd">{ld_json}</script>'
            f"{adsense_head}\n"
            f"  <!-- SEO_META_END -->"
        )
        out = re.sub(
            r"<!-- SEO_META_START -->.*?<!-- SEO_META_END -->",
            lambda _: seo_block,
            html_text,
            count=1,
            flags=re.DOTALL,
        )
        return re.sub(
            r"<!-- SSR_BODY_START -->.*?<!-- SSR_BODY_END -->",
            lambda _: f"<!-- SSR_BODY_START -->{ssr_html}<!-- SSR_BODY_END -->",
            out,
            count=1,
            flags=re.DOTALL,
        )

    def do_OPTIONS(self) -> None:
        self.send_response(HTTPStatus.NO_CONTENT)
        self._send_cors_headers()
        self.end_headers()

    def do_HEAD(self) -> None:
        self._head_only = True
        try:
            self.do_GET()
        finally:
            self._head_only = False

    def do_GET(self) -> None:
        parsed = urlparse(self.path)
        path = parsed.path
        query = parse_qs(parsed.query)

        if path == "/favicon.ico":
            logo_file = STATIC_DIR / "images" / "logo.jpeg"
            if not logo_file.is_file():
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "Favicon not found"})
                return
            content = logo_file.read_bytes()
            self.send_response(HTTPStatus.OK)
            self.send_header("Content-Type", "image/jpeg")
            self.send_header("Content-Length", str(len(content)))
            self.end_headers()
            self._write_body(content)
            return

        if path == "/ads.txt":
            with open_db(self.db_path) as conn:
                ads_cfg = _get_adsense_config(conn)
            cid = ads_cfg["client_id"]
            if cid.startswith("ca-pub-"):
                pub_id = cid.replace("ca-", "", 1)
                body = f"google.com, {pub_id}, DIRECT, f08c47fec0942fa0\n".encode("utf-8")
            else:
                body = b"# Set Publisher ID Google AdSense di halaman /admin\n"
            self.send_response(HTTPStatus.OK)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self._write_body(body)
            return

        if path == "/api/adsense-config":
            with open_db(self.db_path) as conn:
                cfg = _get_adsense_config(conn)
            self._send_json(HTTPStatus.OK, cfg)
            return

        if path == "/api/weather-summary":
            try:
                items = _fetch_open_meteo_summary(self.db_path)
                self._send_json(HTTPStatus.OK, {"source": "open-meteo", "items": items})
            except Exception as exc:
                self._send_json(HTTPStatus.OK, {"source": "open-meteo", "items": [], "error": str(exc)})
            return

        if path == "/api/news-feed":
            try:
                items = _fetch_hiking_news_rss(limit=6)
                self._send_json(HTTPStatus.OK, {"source": "google-news-rss", "items": items})
            except Exception as exc:
                self._send_json(HTTPStatus.OK, {"source": "google-news-rss", "items": [], "error": str(exc)})
            return

        if path == "/robots.txt":
            base = self._base_url()
            body = (
                "User-agent: *\n"
                "Allow: /\n"
                "Disallow: /admin\n"
                "Disallow: /api/admin/\n"
                f"Sitemap: {base}/sitemap.xml\n"
            ).encode("utf-8")
            self.send_response(HTTPStatus.OK)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self._write_body(body)
            return

        if path == "/sitemap.xml":
            base = self._base_url()
            urls: list[tuple[str, str, str]] = [
                (f"{base}/", "", "1.0"),
                (f"{base}/artikel", "", "0.8"),
                (f"{base}/survival", "", "0.8"),
                (f"{base}/kata-alam", "", "0.7"),
                (f"{base}/toko", "", "0.7"),
                (f"{base}/kuis-anak-gunung", "", "0.7"),
                (f"{base}/tentang", "", "0.5"),
                (f"{base}/privasi", "", "0.5"),
                (f"{base}/kontak", "", "0.5"),
                (f"{base}/disclaimer", "", "0.5"),
            ]
            with open_db(self.db_path) as conn:
                for (mid, updated) in conn.execute(
                    "SELECT id, created_at FROM hiking_maps WHERE is_approved = 1 ORDER BY created_at DESC"
                ).fetchall():
                    urls.append((f"{base}/gunung/{urllib.parse.quote(mid)}", str(updated or "")[:10], "0.8"))
                for (bid, updated) in conn.execute(
                    "SELECT id, updated_at FROM blog_posts WHERE is_published = 1 ORDER BY updated_at DESC"
                ).fetchall():
                    urls.append((f"{base}/artikel/{urllib.parse.quote(bid)}", str(updated or "")[:10], "0.7"))
                for (sid, updated) in conn.execute(
                    "SELECT id, updated_at FROM survival_guides WHERE is_active = 1 ORDER BY updated_at DESC"
                ).fetchall():
                    urls.append((f"{base}/survival/{urllib.parse.quote(sid)}", str(updated or "")[:10], "0.7"))
            xml_items = []
            for loc, lastmod, prio in urls:
                lm_tag = f"<lastmod>{html.escape(lastmod)}</lastmod>" if lastmod else ""
                xml_items.append(f"  <url><loc>{html.escape(loc)}</loc>{lm_tag}<priority>{prio}</priority></url>")
            xml_body = (
                '<?xml version="1.0" encoding="UTF-8"?>\n'
                '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'
                + "\n".join(xml_items)
                + "\n</urlset>\n"
            ).encode("utf-8")
            self._send_compressed(HTTPStatus.OK, "application/xml; charset=utf-8", xml_body)
            return

        if (
            path in {"/", "/index.html", "/admin", "/artikel", "/survival", "/kata-alam", "/toko", "/tentang", "/privasi", "/kontak", "/disclaimer", "/kuis-anak-gunung"}
            or path.startswith("/gunung/")
            or path.startswith("/artikel/")
            or path.startswith("/survival/")
        ):
            index_file = STATIC_DIR / "index.html"
            if not index_file.exists():
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "index.html not found"})
                return
            html_text = index_file.read_text(encoding="utf-8")
            content = self._inject_seo_meta(html_text, path).encode("utf-8")
            self._send_compressed(HTTPStatus.OK, "text/html; charset=utf-8", content)
            return

        if path.startswith("/uploads/"):
            rel = path[len("/uploads/"):]
            uploads_root = (Path(self.db_path).resolve().parent / "uploads").resolve()
            target = (uploads_root / rel).resolve()
            if not target.is_relative_to(uploads_root) or not target.is_file():
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "File tidak ditemukan."})
                return
            suffix = target.suffix.lower()
            ctype = {
                ".jpg": "image/jpeg",
                ".jpeg": "image/jpeg",
                ".png": "image/png",
                ".webp": "image/webp",
                ".gif": "image/gif",
            }.get(suffix, "application/octet-stream")
            content = target.read_bytes()
            self._send_compressed(HTTPStatus.OK, ctype, content, cache_control="public, max-age=604800")
            return

        if path.startswith("/static/"):
            rel = path[len("/static/"):]
            target = (STATIC_DIR / rel).resolve()
            static_root = STATIC_DIR.resolve()
            if not target.is_relative_to(static_root) or not target.is_file():
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "File tidak ditemukan."})
                return
            suffix = target.suffix.lower()
            ctype = {
                ".jpg": "image/jpeg",
                ".jpeg": "image/jpeg",
                ".png": "image/png",
                ".webp": "image/webp",
                ".gif": "image/gif",
                ".mp4": "video/mp4",
                ".svg": "image/svg+xml",
                ".css": "text/css; charset=utf-8",
                ".js": "application/javascript; charset=utf-8",
                ".json": "application/json; charset=utf-8",
            }.get(suffix, "application/octet-stream")
            content = target.read_bytes()
            self._send_compressed(HTTPStatus.OK, ctype, content, cache_control="public, max-age=604800")
            return

        if path == "/api/health":
            self._send_json(HTTPStatus.OK, {"status": "ok"})
            return

        if path == "/api/maps":
            q = (query.get("q", [""])[0]).strip().lower()
            island = (query.get("island", ["Semua"])[0]).strip()
            province = (query.get("province", ["Semua"])[0]).strip()
            include_pending = query.get("include_pending", ["0"])[0] == "1"
            is_admin = is_valid_admin_token(self.headers.get("Authorization", ""))
            with open_db(self.db_path) as conn:
                conn.row_factory = sqlite3.Row
                if include_pending and is_admin:
                    rows = conn.execute(
                        "SELECT * FROM hiking_maps ORDER BY created_at DESC"
                    ).fetchall()
                else:
                    rows = conn.execute(
                        "SELECT * FROM hiking_maps WHERE is_approved = 1 ORDER BY created_at DESC"
                    ).fetchall()
            maps = [_row_to_dict(r) for r in rows]
            if island and island != "Semua":
                maps = [m for m in maps if m["island"] == island]
            if province and province != "Semua":
                p_low = province.lower()
                maps = [m for m in maps if p_low in m["province"].lower()]
            if q:
                maps = [
                    m
                    for m in maps
                    if q in m["mountain_name"].lower()
                    or q in m["province"].lower()
                    or q in m["trail_name"].lower()
                    or q in m["uploader_name"].lower()
                ]
            self._send_json(HTTPStatus.OK, {"maps": maps})
            return

        download_match = re.fullmatch(r"/api/maps/([^/]+)/download", path)
        if download_match:
            map_id = download_match.group(1)
            fmt = (query.get("format", ["json"])[0]).lower()
            with open_db(self.db_path) as conn:
                conn.row_factory = sqlite3.Row
                row = conn.execute(
                    "SELECT * FROM hiking_maps WHERE id = ?", (map_id,)
                ).fetchone()
                if row is None:
                    self._send_json(
                        HTTPStatus.NOT_FOUND, {"error": "Peta tidak ditemukan."}
                    )
                    return
                conn.execute(
                    "UPDATE hiking_maps SET download_count = download_count + 1 WHERE id = ?",
                    (map_id,),
                )
                row = conn.execute(
                    "SELECT * FROM hiking_maps WHERE id = ?", (map_id,)
                ).fetchone()

            data = _row_to_dict(row)
            base_name = _safe_filename(
                f"{data['mountain_name']}-{data['trail_name']}"
            )
            if fmt == "gpx":
                with open_db(self.db_path) as conn:
                    cache_row = conn.execute(
                        "SELECT polylines_json FROM osm_trail_cache WHERE map_id = ?",
                        (map_id,),
                    ).fetchone()
                osm_lines = json.loads(cache_row[0]) if cache_row else None
                self._send_file(
                    f"{base_name}.gpx",
                    "application/gpx+xml; charset=utf-8",
                    export_gpx(data, osm_polylines=osm_lines),
                )
            elif fmt == "geojson":
                self._send_file(
                    f"{base_name}.geojson",
                    "application/geo+json; charset=utf-8",
                    export_geojson(data),
                )
            else:
                self._send_file(
                    f"{base_name}.json",
                    "application/json; charset=utf-8",
                    json.dumps(data, ensure_ascii=False, indent=2),
                )
            return

        osm_match = re.fullmatch(r"/api/maps/([^/]+)/osm-trails", path)
        if osm_match:
            map_id = osm_match.group(1)
            with open_db(self.db_path) as conn:
                conn.row_factory = sqlite3.Row
                row = conn.execute(
                    "SELECT * FROM hiking_maps WHERE id = ?", (map_id,)
                ).fetchone()
                if row is None:
                    self._send_json(
                        HTTPStatus.NOT_FOUND, {"error": "Peta tidak ditemukan."}
                    )
                    return
                cached = conn.execute(
                    "SELECT polylines_json FROM osm_trail_cache WHERE map_id = ?",
                    (map_id,),
                ).fetchone()

            if cached is not None:
                polylines = json.loads(cached[0])
            else:
                try:
                    polylines = fetch_osm_trails_for_map(_row_to_dict(row))
                except Exception:
                    polylines = []
                if polylines:
                    now = datetime.now(timezone.utc).isoformat()
                    with open_db(self.db_path) as conn:
                        conn.execute(
                            """
                            INSERT OR REPLACE INTO osm_trail_cache (map_id, polylines_json, fetched_at)
                            VALUES (?, ?, ?)
                            """,
                            (map_id, json.dumps(polylines), now),
                        )

            self._send_json(
                HTTPStatus.OK,
                {
                    "map_id": map_id,
                    "way_count": len(polylines),
                    "point_count": sum(len(line) for line in polylines),
                    "polylines": polylines,
                },
            )
            return

        detail_match = re.fullmatch(r"/api/maps/([^/]+)", path)
        if detail_match:
            map_id = detail_match.group(1)
            with open_db(self.db_path) as conn:
                conn.row_factory = sqlite3.Row
                row = conn.execute(
                    "SELECT * FROM hiking_maps WHERE id = ?", (map_id,)
                ).fetchone()
            if row is None:
                self._send_json(
                    HTTPStatus.NOT_FOUND, {"error": "Peta tidak ditemukan."}
                )
                return
            self._send_json(HTTPStatus.OK, _row_to_dict(row))
            return

        if path == "/api/posts":
            q = (query.get("q", [""])[0]).strip().lower()
            category = (query.get("category", ["Semua"])[0]).strip()
            include_drafts = query.get("include_drafts", ["0"])[0] == "1"
            is_admin = is_valid_admin_token(self.headers.get("Authorization", ""))
            with open_db(self.db_path) as conn:
                conn.row_factory = sqlite3.Row
                if include_drafts and is_admin:
                    rows = conn.execute(
                        "SELECT * FROM blog_posts ORDER BY created_at DESC"
                    ).fetchall()
                else:
                    rows = conn.execute(
                        "SELECT * FROM blog_posts WHERE is_published = 1 ORDER BY updated_at DESC"
                    ).fetchall()
            posts = [_blog_row_to_dict(r) for r in rows]
            if category and category != "Semua":
                posts = [p for p in posts if p["category"] == category]
            if q:
                posts = [
                    p
                    for p in posts
                    if q in p["title"].lower()
                    or q in p["summary"].lower()
                    or q in p["content"].lower()
                    or q in p["mountain_name"].lower()
                ]
            self._send_json(HTTPStatus.OK, {"posts": posts})
            return

        post_detail_match = re.fullmatch(r"/api/posts/([^/]+)", path)
        if post_detail_match:
            post_id = post_detail_match.group(1)
            with open_db(self.db_path) as conn:
                conn.row_factory = sqlite3.Row
                row = conn.execute(
                    "SELECT * FROM blog_posts WHERE id = ?", (post_id,)
                ).fetchone()
            if row is None or (
                not row["is_published"]
                and not is_valid_admin_token(self.headers.get("Authorization", ""))
            ):
                self._send_json(
                    HTTPStatus.NOT_FOUND, {"error": "Artikel tidak ditemukan."}
                )
                return
            self._send_json(HTTPStatus.OK, _blog_row_to_dict(row))
            return

        go_match = re.fullmatch(r"/api/products/([^/]+)/go", path)
        if go_match:
            prod_id = urllib.parse.unquote(go_match.group(1))
            platform = (query.get("platform", ["tiktok"])[0]).strip().lower()
            with open_db(self.db_path) as conn:
                conn.row_factory = sqlite3.Row
                row = conn.execute(
                    "SELECT shopee_url, tiktok_url FROM outdoor_products WHERE id = ?",
                    (prod_id,),
                ).fetchone()
                if not row:
                    self._send_json(HTTPStatus.NOT_FOUND, {"error": "Produk tidak ditemukan."})
                    return
                target = (
                    (row["shopee_url"] or row["tiktok_url"])
                    if platform == "shopee"
                    else (row["tiktok_url"] or row["shopee_url"])
                )
                if not target:
                    self._send_json(HTTPStatus.NOT_FOUND, {"error": "Link affiliate belum tersedia."})
                    return
                conn.execute(
                    "UPDATE outdoor_products SET click_count = click_count + 1 WHERE id = ?",
                    (prod_id,),
                )
            self.send_response(HTTPStatus.FOUND)
            self.send_header("Location", target)
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            return

        if path == "/api/quotes":
            q = (query.get("q", [""])[0]).strip().lower()
            include_inactive = query.get("include_inactive", ["0"])[0] == "1"
            is_admin = is_valid_admin_token(self.headers.get("Authorization", ""))
            with open_db(self.db_path) as conn:
                conn.row_factory = sqlite3.Row
                if include_inactive and is_admin:
                    rows = conn.execute(
                        "SELECT * FROM nature_quotes ORDER BY created_at DESC"
                    ).fetchall()
                else:
                    rows = conn.execute(
                        "SELECT * FROM nature_quotes WHERE is_active = 1 ORDER BY created_at DESC"
                    ).fetchall()
            items = [_quote_row_to_dict(r) for r in rows]
            if q:
                items = [
                    x
                    for x in items
                    if q in x["quote"].lower()
                    or q in x["author"].lower()
                    or q in x["tag"].lower()
                ]
            self._send_json(HTTPStatus.OK, {"quotes": items})
            return

        if path == "/api/survival":
            q = (query.get("q", [""])[0]).strip().lower()
            cat = (query.get("category", ["Semua"])[0]).strip()
            include_inactive = query.get("include_inactive", ["0"])[0] == "1"
            is_admin = is_valid_admin_token(self.headers.get("Authorization", ""))
            with open_db(self.db_path) as conn:
                conn.row_factory = sqlite3.Row
                if include_inactive and is_admin:
                    rows = conn.execute(
                        "SELECT * FROM survival_guides ORDER BY created_at DESC"
                    ).fetchall()
                else:
                    rows = conn.execute(
                        "SELECT * FROM survival_guides WHERE is_active = 1 ORDER BY created_at DESC"
                    ).fetchall()
            items = [_survival_row_to_dict(r) for r in rows]
            if cat and cat != "Semua":
                items = [x for x in items if x["category"] == cat]
            if q:
                items = [
                    x
                    for x in items
                    if q in x["title"].lower()
                    or q in x["summary"].lower()
                    or q in x["category"].lower()
                ]
            self._send_json(HTTPStatus.OK, {"guides": items})
            return

        if path == "/api/products":
            q = (query.get("q", [""])[0]).strip().lower()
            category = (query.get("category", ["Semua"])[0]).strip()
            include_inactive = query.get("include_inactive", ["0"])[0] == "1"
            is_admin = is_valid_admin_token(self.headers.get("Authorization", ""))
            with open_db(self.db_path) as conn:
                conn.row_factory = sqlite3.Row
                if include_inactive and is_admin:
                    rows = conn.execute(
                        "SELECT * FROM outdoor_products ORDER BY created_at DESC"
                    ).fetchall()
                else:
                    rows = conn.execute(
                        "SELECT * FROM outdoor_products WHERE is_active = 1 ORDER BY created_at DESC"
                    ).fetchall()
            products = [_product_row_to_dict(r) for r in rows]
            if category and category != "Semua":
                products = [p for p in products if p["category"] == category]
            if q:
                products = [
                    p
                    for p in products
                    if q in p["name"].lower()
                    or q in p["category"].lower()
                    or q in p["description"].lower()
                ]
            self._send_json(HTTPStatus.OK, {"products": products})
            return

        if path == "/api/quiz":
            q = (query.get("q", [""])[0]).strip().lower()
            include_inactive = query.get("include_inactive", ["0"])[0] == "1"
            is_admin = is_valid_admin_token(self.headers.get("Authorization", ""))
            with open_db(self.db_path) as conn:
                conn.row_factory = sqlite3.Row
                if include_inactive and is_admin:
                    rows = conn.execute(
                        "SELECT * FROM quiz_questions ORDER BY created_at DESC"
                    ).fetchall()
                else:
                    rows = conn.execute(
                        "SELECT * FROM quiz_questions WHERE is_active = 1 ORDER BY created_at DESC"
                    ).fetchall()
            items = [_quiz_row_to_dict(r) for r in rows]
            if q:
                items = [
                    x
                    for x in items
                    if q in x["q"].lower() or q in x["cat"].lower()
                ]
            self._send_json(HTTPStatus.OK, {"questions": items})
            return

        if path == "/api/site-config":
            with open_db(self.db_path) as conn:
                cfg = _get_site_config(conn)
            self._send_json(HTTPStatus.OK, cfg)
            return

        if path == "/api/admin/audit-logs":
            if not self._require_admin():
                return
            with open_db(self.db_path) as conn:
                conn.row_factory = sqlite3.Row
                rows = conn.execute(
                    "SELECT * FROM admin_audit_logs ORDER BY id DESC LIMIT 100"
                ).fetchall()
            logs = [
                {
                    "id": r["id"],
                    "action": r["action"],
                    "detail": r["detail"],
                    "created_at": r["created_at"],
                }
                for r in rows
            ]
            self._send_json(HTTPStatus.OK, {"logs": logs})
            return

        if path == "/api/admin/quiz-attempts":
            if not self._require_admin():
                return
            q = (query.get("q", [""])[0]).strip().lower()
            platform = (query.get("platform", ["Semua"])[0]).strip()
            with open_db(self.db_path) as conn:
                conn.row_factory = sqlite3.Row
                rows = conn.execute(
                    "SELECT * FROM quiz_attempts ORDER BY created_at DESC"
                ).fetchall()
            all_items = [
                {
                    "id": r["id"],
                    "participant_name": r["participant_name"],
                    "social_platform": r["social_platform"],
                    "social_handle": r["social_handle"],
                    "exec_code": r["exec_code"],
                    "score_pct": int(r["score_pct"] or 0),
                    "correct_count": int(r["correct_count"] or 0),
                    "predicate": r["predicate"],
                    "created_at": r["created_at"],
                }
                for r in rows
            ]
            platform_counts: dict[str, int] = {}
            for x in all_items:
                p_name = x["social_platform"] or "Lainnya"
                platform_counts[p_name] = platform_counts.get(p_name, 0) + 1
            filtered = all_items
            if platform and platform != "Semua":
                filtered = [x for x in filtered if x["social_platform"] == platform]
            if q:
                filtered = [
                    x
                    for x in filtered
                    if q in x["participant_name"].lower()
                    or q in x["social_handle"].lower()
                    or q in x["exec_code"].lower()
                    or q in x["predicate"].lower()
                ]
            self._send_json(
                HTTPStatus.OK,
                {
                    "attempts": filtered,
                    "total": len(all_items),
                    "platform_counts": platform_counts,
                },
            )
            return

        if path == "/api/admin/backup-db":
            if not self._require_admin():
                return
            stamp = datetime.now(timezone.utc).strftime("%Y%m%d-%H%M")
            if _is_mysql_enabled():
                dump: dict[str, Any] = {}
                with open_db(self.db_path) as conn:
                    conn.row_factory = sqlite3.Row
                    for tbl in [
                        "hiking_maps",
                        "blog_posts",
                        "outdoor_products",
                        "nature_quotes",
                        "survival_guides",
                        "quiz_questions",
                        "quiz_attempts",
                        "site_settings",
                        "admin_audit_logs",
                    ]:
                        rows = conn.execute(f"SELECT * FROM `{tbl}`").fetchall()
                        dump[tbl] = [{k: r[k] for k in r.keys()} for r in rows]
                data = json.dumps(dump, ensure_ascii=False, indent=2).encode("utf-8")
                self.send_response(HTTPStatus.OK)
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.send_header(
                    "Content-Disposition", f'attachment; filename="mysql-backup-{stamp}.json"'
                )
            else:
                with tempfile.NamedTemporaryFile(suffix=".db") as tmp:
                    with sqlite3.connect(self.db_path) as src, sqlite3.connect(tmp.name) as dst:
                        src.backup(dst)
                    data = Path(tmp.name).read_bytes()
                self.send_response(HTTPStatus.OK)
                self.send_header("Content-Type", "application/x-sqlite3")
                self.send_header(
                    "Content-Disposition", f'attachment; filename="maps-backup-{stamp}.db"'
                )
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self._write_body(data)
            return

        if path == "/api/admin/stats":
            if not is_valid_admin_token(self.headers.get("Authorization", "")):
                self._send_json(
                    HTTPStatus.UNAUTHORIZED, {"error": "Akses admin ditolak."}
                )
                return
            with open_db(self.db_path) as conn:
                conn.row_factory = sqlite3.Row
                total_maps, total_downloads = conn.execute(
                    "SELECT COUNT(*), COALESCE(SUM(download_count), 0) FROM hiking_maps"
                ).fetchone()
                pending_maps = conn.execute(
                    "SELECT COUNT(*) FROM hiking_maps WHERE is_approved = 0"
                ).fetchone()[0]
                status_rows = conn.execute(
                    "SELECT trail_status, COUNT(*) FROM hiking_maps GROUP BY trail_status"
                ).fetchall()
                status_counts = {"Buka": 0, "Waspada": 0, "Tutup": 0}
                for st, cnt in status_rows:
                    status_counts[str(st or "Buka")] = int(cnt)
                total_posts = conn.execute(
                    "SELECT COUNT(*) FROM blog_posts"
                ).fetchone()[0]
                published_posts = conn.execute(
                    "SELECT COUNT(*) FROM blog_posts WHERE is_published = 1"
                ).fetchone()[0]
                total_products, total_product_clicks = conn.execute(
                    "SELECT COUNT(*), COALESCE(SUM(click_count), 0) FROM outdoor_products"
                ).fetchone()
                top_maps = [
                    {
                        "id": r["id"],
                        "mountain_name": r["mountain_name"],
                        "trail_name": r["trail_name"],
                        "download_count": r["download_count"],
                    }
                    for r in conn.execute(
                        "SELECT id, mountain_name, trail_name, download_count FROM hiking_maps ORDER BY download_count DESC LIMIT 5"
                    ).fetchall()
                ]
                top_products = [
                    {
                        "id": r["id"],
                        "name": r["name"],
                        "category": r["category"],
                        "click_count": r["click_count"],
                    }
                    for r in conn.execute(
                        "SELECT id, name, category, click_count FROM outdoor_products ORDER BY click_count DESC LIMIT 5"
                    ).fetchall()
                ]
            self._send_json(
                HTTPStatus.OK,
                {
                    "total_maps": int(total_maps or 0),
                    "total_downloads": int(total_downloads or 0),
                    "pending_maps": int(pending_maps or 0),
                    "status_counts": status_counts,
                    "total_posts": int(total_posts or 0),
                    "published_posts": int(published_posts or 0),
                    "draft_posts": int(total_posts or 0) - int(published_posts or 0),
                    "total_products": int(total_products or 0),
                    "total_product_clicks": int(total_product_clicks or 0),
                    "top_maps": top_maps,
                    "top_products": top_products,
                },
            )
            return

        self._send_json(HTTPStatus.NOT_FOUND, {"error": "Endpoint tidak ditemukan."})

    def _read_json_body(self) -> dict[str, Any] | None:
        try:
            length = int(self.headers.get("Content-Length", "0"))
            raw = self.rfile.read(length).decode("utf-8")
            data = json.loads(raw)
            return data if isinstance(data, dict) else None
        except (ValueError, UnicodeDecodeError):
            return None

    def _require_admin(self) -> bool:
        if is_valid_admin_token(self.headers.get("Authorization", "")):
            return True
        self._send_json(
            HTTPStatus.UNAUTHORIZED,
            {"error": "Token admin tidak valid atau sudah kedaluwarsa."},
        )
        return False

    def do_POST(self) -> None:
        path = urlparse(self.path).path

        if path == "/api/admin/login":
            payload = self._read_json_body()
            if payload is None:
                self._send_json(
                    HTTPStatus.BAD_REQUEST, {"error": "Body JSON tidak valid."}
                )
                return
            email = str(payload.get("email") or "").strip().lower()
            password = str(payload.get("password") or "")
            expected_email = get_admin_email().strip().lower()
            expected_password = get_admin_password(self.db_path)
            if not expected_email or not expected_password:
                self._send_json(
                    HTTPStatus.UNAUTHORIZED, {"error": "Kredensial admin belum dikonfigurasi di .env."}
                )
                return
            if not hmac.compare_digest(email, expected_email) or not hmac.compare_digest(password, expected_password):
                self._send_json(
                    HTTPStatus.UNAUTHORIZED, {"error": "Email atau password admin salah."}
                )
                return
            self._send_json(
                HTTPStatus.OK,
                {"token": issue_admin_token(), "role": "admin"},
            )
            return

        if path == "/api/quiz/attempts":
            payload = self._read_json_body()
            if payload is None:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Body JSON tidak valid."})
                return
            name = str(payload.get("participant_name") or "").strip()
            platform = str(payload.get("social_platform") or "Instagram").strip()
            handle = str(payload.get("social_handle") or "").strip()
            exec_code = str(payload.get("exec_code") or "").strip()
            if not name or not handle:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Nama dan akun media sosial wajib diisi."})
                return
            if not handle.startswith("@"):
                handle = "@" + handle
            aid = "qa-" + uuid.uuid4().hex[:8]
            now = datetime.now(timezone.utc).isoformat()
            score_pct = int(payload.get("score_pct") or 0)
            correct_count = int(payload.get("correct_count") or 0)
            predicate = str(payload.get("predicate") or "Pendaki Pemula").strip()
            with open_db(self.db_path) as conn:
                conn.execute(
                    """
                    INSERT INTO quiz_attempts (
                        id, participant_name, social_platform, social_handle,
                        exec_code, score_pct, correct_count, predicate, created_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (aid, name, platform, handle, exec_code, score_pct, correct_count, predicate, now),
                )
            self._send_json(HTTPStatus.CREATED, {"id": aid, "exec_code": exec_code})
            return

        if path == "/api/admin/adsense":
            if not self._require_admin():
                return
            payload = self._read_json_body()
            if payload is None:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Body JSON tidak valid."})
                return
            client_id = str(payload.get("client_id") or "").strip()
            if client_id and not re.fullmatch(r"ca-pub-\d{10,20}", client_id):
                self._send_json(
                    HTTPStatus.BAD_REQUEST,
                    {"error": "Format Publisher ID harus seperti ca-pub-1234567890123456."},
                )
                return
            updates = {
                "adsense_enabled": "1" if payload.get("enabled", True) else "0",
                "adsense_client_id": client_id,
                "adsense_slot_home": str(payload.get("slot_home") or "").strip(),
                "adsense_slot_mountain": str(payload.get("slot_mountain") or "").strip(),
                "adsense_slot_article": str(payload.get("slot_article") or "").strip(),
            }
            with open_db(self.db_path) as conn:
                for k, v in updates.items():
                    conn.execute(
                        "INSERT INTO site_settings (`key`, `value`) VALUES (?, ?) "
                        "ON CONFLICT(`key`) DO UPDATE SET `value` = excluded.`value`",
                        (k, v),
                    )
                cfg = _get_adsense_config(conn)
            self._send_json(HTTPStatus.OK, cfg)
            return

        if path == "/api/admin/products":
            if not self._require_admin():
                return
            payload = self._read_json_body()
            if payload is None:
                self._send_json(
                    HTTPStatus.BAD_REQUEST, {"error": "Body JSON tidak valid."}
                )
                return
            ok, err = validate_product_payload(payload)
            if not ok:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": err})
                return
            with open_db(self.db_path) as conn:
                record = _insert_product_record(conn, payload)
            self._send_json(HTTPStatus.CREATED, record)
            return

        if path == "/api/admin/products/import-csv":
            if not self._require_admin():
                return
            payload = self._read_json_body()
            if payload is None or not isinstance(payload.get("csv"), str):
                self._send_json(
                    HTTPStatus.BAD_REQUEST, {"error": "Kirim JSON dengan field 'csv' berupa teks."}
                )
                return
            with open_db(self.db_path) as conn:
                result = import_products_from_csv(conn, payload["csv"])
            status = HTTPStatus.CREATED if result["imported"] > 0 else HTTPStatus.BAD_REQUEST
            self._send_json(status, result)
            return

        if path == "/api/admin/change-password":
            if not self._require_admin():
                return
            payload = self._read_json_body()
            if payload is None:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Body JSON tidak valid."})
                return
            current_pw = str(payload.get("current_password") or "")
            new_pw = str(payload.get("new_password") or "")
            if not hmac.compare_digest(current_pw, get_admin_password(self.db_path)):
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Password saat ini salah."})
                return
            if len(new_pw) < 6:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Password baru minimal 6 karakter."})
                return
            with open_db(self.db_path) as conn:
                conn.execute(
                    "INSERT INTO site_settings (`key`, `value`) VALUES ('admin_password_override', ?) "
                    "ON CONFLICT(`key`) DO UPDATE SET `value` = excluded.`value`",
                    (new_pw,),
                )
                _log_admin_action(conn, "Ganti Password", "Password admin diperbarui.")
            self._send_json(HTTPStatus.OK, {"ok": True})
            return

        if path == "/api/admin/site-config":
            if not self._require_admin():
                return
            payload = self._read_json_body()
            if payload is None:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Body JSON tidak valid."})
                return
            with open_db(self.db_path) as conn:
                if "require_map_moderation" in payload:
                    val = "1" if payload["require_map_moderation"] else "0"
                    conn.execute(
                        "INSERT INTO site_settings (`key`, `value`) VALUES ('require_map_moderation', ?) "
                        "ON CONFLICT(`key`) DO UPDATE SET `value` = excluded.`value`",
                        (val,),
                    )
                if isinstance(payload.get("legal_pages"), dict):
                    conn.execute(
                        "INSERT INTO site_settings (`key`, `value`) VALUES ('legal_pages_json', ?) "
                        "ON CONFLICT(`key`) DO UPDATE SET `value` = excluded.`value`",
                        (json.dumps(payload["legal_pages"], ensure_ascii=False),),
                    )
                if isinstance(payload.get("poster_config"), dict):
                    conn.execute(
                        "INSERT INTO site_settings (`key`, `value`) VALUES ('poster_config_json', ?) "
                        "ON CONFLICT(`key`) DO UPDATE SET `value` = excluded.`value`",
                        (json.dumps(payload["poster_config"], ensure_ascii=False),),
                    )
                if isinstance(payload.get("info_board"), dict):
                    conn.execute(
                        "INSERT INTO site_settings (`key`, `value`) VALUES ('info_board_json', ?) "
                        "ON CONFLICT(`key`) DO UPDATE SET `value` = excluded.`value`",
                        (json.dumps(payload["info_board"], ensure_ascii=False),),
                    )
                _log_admin_action(conn, "Pengaturan Situs", "Memperbarui moderasi / halaman informasi situs.")
                cfg = _get_site_config(conn)
            self._send_json(HTTPStatus.OK, cfg)
            return

        if path == "/api/admin/quiz":
            if not self._require_admin():
                return
            payload = self._read_json_body()
            if payload is None:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Body JSON tidak valid."})
                return
            ok, err = validate_quiz_payload(payload)
            if not ok:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": err})
                return
            qid = "qz-" + uuid.uuid4().hex[:8]
            now = datetime.now(timezone.utc).isoformat()
            opts = [str(o).strip() for o in payload["opts"]]
            ans = int(payload.get("ans", 0))
            is_active = 1 if payload.get("is_active", True) else 0
            with open_db(self.db_path) as conn:
                conn.row_factory = sqlite3.Row
                conn.execute(
                    """
                    INSERT INTO quiz_questions (id, cat, q, opts_json, ans, is_active, created_at, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        qid,
                        str(payload.get("cat") or "Pengetahuan Gunung").strip(),
                        str(payload["q"]).strip(),
                        json.dumps(opts, ensure_ascii=False),
                        ans,
                        is_active,
                        now,
                        now,
                    ),
                )
                _log_admin_action(conn, "Tambah Soal Kuis", str(payload["q"]).strip()[:60])
                row = conn.execute("SELECT * FROM quiz_questions WHERE id = ?", (qid,)).fetchone()
            self._send_json(HTTPStatus.CREATED, _quiz_row_to_dict(row))
            return

        if path == "/api/admin/quotes":
            if not self._require_admin():
                return
            payload = self._read_json_body()
            if payload is None:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Body JSON tidak valid."})
                return
            ok, err = validate_quote_payload(payload)
            if not ok:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": err})
                return
            qid = "qt-" + uuid.uuid4().hex[:8]
            now = datetime.now(timezone.utc).isoformat()
            is_active = 1 if payload.get("is_active", True) else 0
            record = {
                "id": qid,
                "quote": str(payload["quote"]).strip(),
                "author": str(payload["author"]).strip(),
                "tag": str(payload.get("tag") or "Filosofi Pendakian").strip(),
                "is_active": bool(is_active),
                "created_at": now,
                "updated_at": now,
            }
            with open_db(self.db_path) as conn:
                conn.execute(
                    """
                    INSERT INTO nature_quotes (id, quote, author, tag, is_active, created_at, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?)
                    """,
                    (qid, record["quote"], record["author"], record["tag"], is_active, now, now),
                )
            self._send_json(HTTPStatus.CREATED, record)
            return

        if path == "/api/admin/survival":
            if not self._require_admin():
                return
            payload = self._read_json_body()
            if payload is None:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Body JSON tidak valid."})
                return
            ok, err = validate_survival_payload(payload)
            if not ok:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": err})
                return
            sid = _safe_filename(str(payload["title"])) + "-" + uuid.uuid4().hex[:6]
            now = datetime.now(timezone.utc).isoformat()
            cat = str(payload.get("category") or "Darurat & Survival").strip()
            bstyle = (
                "background:#fee2e2; color:#991b1b;"
                if cat == "Darurat & Survival"
                else "background:#ecfdf5; color:#047857;"
            )
            steps = [str(s).strip() for s in payload.get("steps", []) if str(s).strip()]
            warnings = [str(w).strip() for w in payload.get("warnings", []) if str(w).strip()]
            youtube_url = str(payload.get("youtube_url") or "").strip()
            visuals = [str(v).strip() for v in payload.get("visuals", []) if str(v).strip()]
            is_active = 1 if payload.get("is_active", True) else 0
            with open_db(self.db_path) as conn:
                conn.row_factory = sqlite3.Row
                conn.execute(
                    """
                    INSERT INTO survival_guides (
                        id, title, category, badge_style, summary, steps_json, warnings_json,
                        youtube_url, visuals_json, is_active, created_at, updated_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        sid,
                        str(payload["title"]).strip(),
                        cat,
                        bstyle,
                        str(payload["summary"]).strip(),
                        json.dumps(steps, ensure_ascii=False),
                        json.dumps(warnings, ensure_ascii=False),
                        youtube_url,
                        json.dumps(visuals, ensure_ascii=False),
                        is_active,
                        now,
                        now,
                    ),
                )
                row = conn.execute("SELECT * FROM survival_guides WHERE id = ?", (sid,)).fetchone()
            self._send_json(HTTPStatus.CREATED, _survival_row_to_dict(row))
            return

        if path == "/api/admin/upload-image":
            if not self._require_admin():
                return
            payload = self._read_json_body()
            if payload is None or not isinstance(payload.get("data_url"), str):
                self._send_json(
                    HTTPStatus.BAD_REQUEST, {"error": "Data gambar tidak valid."}
                )
                return
            data_url = payload["data_url"].strip()
            m = re.match(
                r"^data:image/(jpeg|jpg|png|webp|gif);base64,(.+)$",
                data_url,
                re.IGNORECASE | re.DOTALL,
            )
            if not m:
                self._send_json(
                    HTTPStatus.BAD_REQUEST,
                    {"error": "Format gambar harus JPG, PNG, WEBP, atau GIF."},
                )
                return
            ext = m.group(1).lower()
            if ext == "jpeg":
                ext = "jpg"
            try:
                raw_bytes = base64.b64decode(m.group(2), validate=True)
            except Exception:
                self._send_json(
                    HTTPStatus.BAD_REQUEST, {"error": "Encoding base64 gambar tidak valid."}
                )
                return
            if len(raw_bytes) > 5 * 1024 * 1024:
                self._send_json(
                    HTTPStatus.BAD_REQUEST,
                    {"error": "Ukuran gambar maksimal 5 MB."},
                )
                return
            uploads_dir = Path(self.db_path).resolve().parent / "uploads"
            uploads_dir.mkdir(parents=True, exist_ok=True)
            fname = f"article-{uuid.uuid4().hex[:12]}.{ext}"
            (uploads_dir / fname).write_bytes(raw_bytes)
            self._send_json(HTTPStatus.CREATED, {"url": f"/uploads/{fname}"})
            return

        if path == "/api/admin/posts":
            if not self._require_admin():
                return
            payload = self._read_json_body()
            if payload is None:
                self._send_json(
                    HTTPStatus.BAD_REQUEST, {"error": "Body JSON tidak valid."}
                )
                return
            ok, err = validate_blog_payload(payload)
            if not ok:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": err})
                return
            post_id = _safe_filename(str(payload["title"])) + "-" + uuid.uuid4().hex[:6]
            now = datetime.now(timezone.utc).isoformat()
            is_published = 1 if payload.get("is_published", True) else 0
            image_url = str(payload.get("image_url") or "").strip()
            record = {
                "id": post_id,
                "title": str(payload["title"]).strip(),
                "category": str(payload["category"]).strip(),
                "mountain_name": str(payload.get("mountain_name") or "Umum").strip(),
                "author": str(payload.get("author") or "Admin Peta Gunung").strip(),
                "summary": str(payload["summary"]).strip(),
                "content": str(payload["content"]).strip(),
                "image_url": image_url,
                "is_published": bool(is_published),
                "created_at": now,
                "updated_at": now,
            }
            with open_db(self.db_path) as conn:
                conn.execute(
                    """
                    INSERT INTO blog_posts (
                        id, title, category, mountain_name, author, summary,
                        content, image_url, is_published, created_at, updated_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        record["id"],
                        record["title"],
                        record["category"],
                        record["mountain_name"],
                        record["author"],
                        record["summary"],
                        record["content"],
                        image_url,
                        is_published,
                        now,
                        now,
                    ),
                )
            self._send_json(HTTPStatus.CREATED, record)
            return

        if path != "/api/maps":
            self._send_json(HTTPStatus.NOT_FOUND, {"error": "Endpoint tidak ditemukan."})
            return

        payload = self._read_json_body()
        if payload is None:
            self._send_json(
                HTTPStatus.BAD_REQUEST, {"error": "Body JSON tidak valid."}
            )
            return

        ok, err = validate_map_payload(payload)
        if not ok:
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": err})
            return

        map_id = (
            _safe_filename(f"{payload['mountain_name']}-{payload['trail_name']}")
            + "-"
            + uuid.uuid4().hex[:6]
        )
        now = datetime.now(timezone.utc).isoformat()
        clean_posts = []
        for idx, p in enumerate(payload["posts"], start=1):
            clean_posts.append(
                {
                    "id": str(p.get("id") or f"pos-{idx}"),
                    "name": str(p["name"]).strip(),
                    "elevationMdpl": int(p.get("elevationMdpl") or 0),
                    "latitude": float(p["latitude"]),
                    "longitude": float(p["longitude"]),
                    "type": str(p.get("type") or "pos"),
                    "estimatedTime": str(p.get("estimatedTime") or "-"),
                    "notes": str(p.get("notes") or ""),
                }
            )

        elevation_mdpl = int(
            payload.get("elevation_mdpl")
            or max((p["elevationMdpl"] for p in clean_posts), default=0)
        )

        record = {
            "id": map_id,
            "mountain_name": str(payload["mountain_name"]).strip(),
            "province": str(payload["province"]).strip(),
            "island": str(payload.get("island") or "Lainnya").strip(),
            "elevation_mdpl": elevation_mdpl,
            "trail_name": str(payload["trail_name"]).strip(),
            "difficulty": str(payload.get("difficulty") or "Sedang").strip(),
            "trail_status": str(payload.get("trail_status") or "Buka").strip(),
            "simaksi_info": str(payload.get("simaksi_info") or "Registrasi Basecamp").strip(),
            "image_url": str(payload.get("image_url") or "").strip(),
            "uploader_name": str(payload.get("uploader_name") or "Pendaki Anonim").strip(),
            "description": str(payload.get("description") or "").strip(),
            "posts": clean_posts,
            "download_count": 0,
            "created_at": now,
        }

        with open_db(self.db_path) as conn:
            cfg = _get_site_config(conn)
            is_admin = is_valid_admin_token(self.headers.get("Authorization", ""))
            is_approved = 1 if (is_admin or not cfg["require_map_moderation"]) else 0
            record["is_approved"] = bool(is_approved)
            conn.execute(
                """
                INSERT INTO hiking_maps (
                    id, mountain_name, province, island, elevation_mdpl,
                    trail_name, difficulty, trail_status, simaksi_info, image_url, is_approved,
                    uploader_name, description, posts_json, download_count, created_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?)
                """,
                (
                    record["id"],
                    record["mountain_name"],
                    record["province"],
                    record["island"],
                    record["elevation_mdpl"],
                    record["trail_name"],
                    record["difficulty"],
                    record["trail_status"],
                    record["simaksi_info"],
                    record["image_url"],
                    is_approved,
                    record["uploader_name"],
                    record["description"],
                    json.dumps(record["posts"], ensure_ascii=False),
                    record["created_at"],
                ),
            )

        self._send_json(HTTPStatus.CREATED, record)

    def do_PUT(self) -> None:
        path = urlparse(self.path).path
        post_match = re.fullmatch(r"/api/admin/posts/([^/]+)", path)
        map_match = re.fullmatch(r"/api/admin/maps/([^/]+)", path)
        prod_match = re.fullmatch(r"/api/admin/products/([^/]+)", path)
        quote_match = re.fullmatch(r"/api/admin/quotes/([^/]+)", path)
        surv_match = re.fullmatch(r"/api/admin/survival/([^/]+)", path)
        quiz_match = re.fullmatch(r"/api/admin/quiz/([^/]+)", path)
        if not post_match and not map_match and not prod_match and not quote_match and not surv_match and not quiz_match:
            self._send_json(HTTPStatus.NOT_FOUND, {"error": "Endpoint tidak ditemukan."})
            return
        if not self._require_admin():
            return

        payload = self._read_json_body()
        if payload is None:
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Body JSON tidak valid."})
            return

        if quiz_match:
            qid = quiz_match.group(1)
            ok, err = validate_quiz_payload(payload)
            if not ok:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": err})
                return
            now = datetime.now(timezone.utc).isoformat()
            opts = [str(o).strip() for o in payload["opts"]]
            ans = int(payload.get("ans", 0))
            is_active = 1 if payload.get("is_active", True) else 0
            with open_db(self.db_path) as conn:
                conn.row_factory = sqlite3.Row
                existing = conn.execute("SELECT * FROM quiz_questions WHERE id = ?", (qid,)).fetchone()
                if existing is None:
                    self._send_json(HTTPStatus.NOT_FOUND, {"error": "Soal kuis tidak ditemukan."})
                    return
                conn.execute(
                    """
                    UPDATE quiz_questions
                    SET cat = ?, q = ?, opts_json = ?, ans = ?, is_active = ?, updated_at = ?
                    WHERE id = ?
                    """,
                    (
                        str(payload.get("cat") or existing["cat"]).strip(),
                        str(payload["q"]).strip(),
                        json.dumps(opts, ensure_ascii=False),
                        ans,
                        is_active,
                        now,
                        qid,
                    ),
                )
                _log_admin_action(conn, "Edit Soal Kuis", str(payload["q"]).strip()[:60])
                updated = conn.execute("SELECT * FROM quiz_questions WHERE id = ?", (qid,)).fetchone()
            self._send_json(HTTPStatus.OK, _quiz_row_to_dict(updated))
            return

        if quote_match:
            qid = quote_match.group(1)
            ok, err = validate_quote_payload(payload)
            if not ok:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": err})
                return
            now = datetime.now(timezone.utc).isoformat()
            is_active = 1 if payload.get("is_active", True) else 0
            with open_db(self.db_path) as conn:
                conn.row_factory = sqlite3.Row
                existing = conn.execute("SELECT * FROM nature_quotes WHERE id = ?", (qid,)).fetchone()
                if existing is None:
                    self._send_json(HTTPStatus.NOT_FOUND, {"error": "Kata alam tidak ditemukan."})
                    return
                conn.execute(
                    """
                    UPDATE nature_quotes
                    SET quote = ?, author = ?, tag = ?, is_active = ?, updated_at = ?
                    WHERE id = ?
                    """,
                    (
                        str(payload["quote"]).strip(),
                        str(payload["author"]).strip(),
                        str(payload.get("tag") or "Filosofi Pendakian").strip(),
                        is_active,
                        now,
                        qid,
                    ),
                )
                updated = conn.execute("SELECT * FROM nature_quotes WHERE id = ?", (qid,)).fetchone()
            self._send_json(HTTPStatus.OK, _quote_row_to_dict(updated))
            return

        if surv_match:
            sid = surv_match.group(1)
            ok, err = validate_survival_payload(payload)
            if not ok:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": err})
                return
            now = datetime.now(timezone.utc).isoformat()
            cat = str(payload.get("category") or "Darurat & Survival").strip()
            bstyle = (
                "background:#fee2e2; color:#991b1b;"
                if cat == "Darurat & Survival"
                else "background:#ecfdf5; color:#047857;"
            )
            steps = [str(s).strip() for s in payload.get("steps", []) if str(s).strip()]
            warnings = [str(w).strip() for w in payload.get("warnings", []) if str(w).strip()]
            youtube_url = str(payload.get("youtube_url") or "").strip()
            visuals = [str(v).strip() for v in payload.get("visuals", []) if str(v).strip()]
            is_active = 1 if payload.get("is_active", True) else 0
            with open_db(self.db_path) as conn:
                conn.row_factory = sqlite3.Row
                existing = conn.execute("SELECT * FROM survival_guides WHERE id = ?", (sid,)).fetchone()
                if existing is None:
                    self._send_json(HTTPStatus.NOT_FOUND, {"error": "Panduan tidak ditemukan."})
                    return
                conn.execute(
                    """
                    UPDATE survival_guides
                    SET title = ?, category = ?, badge_style = ?, summary = ?,
                        steps_json = ?, warnings_json = ?, youtube_url = ?, visuals_json = ?,
                        is_active = ?, updated_at = ?
                    WHERE id = ?
                    """,
                    (
                        str(payload["title"]).strip(),
                        cat,
                        bstyle,
                        str(payload["summary"]).strip(),
                        json.dumps(steps, ensure_ascii=False),
                        json.dumps(warnings, ensure_ascii=False),
                        youtube_url,
                        json.dumps(visuals, ensure_ascii=False),
                        is_active,
                        now,
                        sid,
                    ),
                )
                updated = conn.execute("SELECT * FROM survival_guides WHERE id = ?", (sid,)).fetchone()
            self._send_json(HTTPStatus.OK, _survival_row_to_dict(updated))
            return

        if prod_match:
            prod_id = prod_match.group(1)
            ok, err = validate_product_payload(payload)
            if not ok:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": err})
                return
            is_active = 1 if payload.get("is_active", True) else 0
            with open_db(self.db_path) as conn:
                conn.row_factory = sqlite3.Row
                existing = conn.execute(
                    "SELECT * FROM outdoor_products WHERE id = ?", (prod_id,)
                ).fetchone()
                if existing is None:
                    self._send_json(
                        HTTPStatus.NOT_FOUND, {"error": "Produk tidak ditemukan."}
                    )
                    return
                conn.execute(
                    """
                    UPDATE outdoor_products
                    SET name = ?, category = ?, price_label = ?, description = ?,
                        image_url = ?, shopee_url = ?, tiktok_url = ?, is_active = ?
                    WHERE id = ?
                    """,
                    (
                        str(payload["name"]).strip(),
                        str(payload["category"]).strip(),
                        str(payload["price_label"]).strip(),
                        str(payload["description"]).strip(),
                        str(payload.get("image_url") or "").strip(),
                        str(payload.get("shopee_url") or "").strip(),
                        str(payload.get("tiktok_url") or "").strip(),
                        is_active,
                        prod_id,
                    ),
                )
                updated = conn.execute(
                    "SELECT * FROM outdoor_products WHERE id = ?", (prod_id,)
                ).fetchone()
            self._send_json(HTTPStatus.OK, _product_row_to_dict(updated))
            return

        if map_match:
            map_id = map_match.group(1)
            with open_db(self.db_path) as conn:
                conn.row_factory = sqlite3.Row
                existing = conn.execute(
                    "SELECT * FROM hiking_maps WHERE id = ?", (map_id,)
                ).fetchone()
                if existing is None:
                    self._send_json(
                        HTTPStatus.NOT_FOUND, {"error": "Peta tidak ditemukan."}
                    )
                    return
                mountain_name = str(payload.get("mountain_name") or existing["mountain_name"]).strip()
                province = str(payload.get("province") or existing["province"]).strip()
                island = str(payload.get("island") or existing["island"]).strip()
                elevation_mdpl = int(payload.get("elevation_mdpl") if payload.get("elevation_mdpl") is not None else existing["elevation_mdpl"])
                trail_name = str(payload.get("trail_name") or existing["trail_name"]).strip()
                difficulty = str(payload.get("difficulty") or existing["difficulty"]).strip()
                trail_status = str(payload.get("trail_status") or existing["trail_status"]).strip()
                simaksi_info = str(payload.get("simaksi_info") or existing["simaksi_info"]).strip()
                image_url = str(
                    payload.get("image_url")
                    if "image_url" in payload
                    else (existing["image_url"] if "image_url" in existing.keys() else "")
                ).strip()
                description = str(payload.get("description") if "description" in payload else existing["description"]).strip()
                posts_json = (
                    json.dumps(payload["posts"], ensure_ascii=False)
                    if isinstance(payload.get("posts"), list) and len(payload["posts"]) >= 2
                    else existing["posts_json"]
                )
                is_approved = (
                    (1 if payload["is_approved"] else 0)
                    if "is_approved" in payload
                    else (existing["is_approved"] if "is_approved" in existing.keys() else 1)
                )
                conn.execute(
                    """
                    UPDATE hiking_maps
                    SET mountain_name = ?, province = ?, island = ?, elevation_mdpl = ?,
                        trail_name = ?, difficulty = ?, trail_status = ?, simaksi_info = ?,
                        image_url = ?, description = ?, posts_json = ?, is_approved = ?
                    WHERE id = ?
                    """,
                    (
                        mountain_name, province, island, elevation_mdpl,
                        trail_name, difficulty, trail_status, simaksi_info,
                        image_url, description, posts_json, is_approved, map_id,
                    ),
                )
                _log_admin_action(conn, "Edit Jalur Gunung", f"{mountain_name} — {trail_name} ({trail_status})")
                updated = conn.execute(
                    "SELECT * FROM hiking_maps WHERE id = ?", (map_id,)
                ).fetchone()
            self._send_json(HTTPStatus.OK, _row_to_dict(updated))
            return

        ok, err = validate_blog_payload(payload)
        if not ok:
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": err})
            return

        post_id = post_match.group(1)  # type: ignore[union-attr]
        now = datetime.now(timezone.utc).isoformat()
        is_published = 1 if payload.get("is_published", True) else 0
        with open_db(self.db_path) as conn:
            conn.row_factory = sqlite3.Row
            existing = conn.execute(
                "SELECT * FROM blog_posts WHERE id = ?", (post_id,)
            ).fetchone()
            if existing is None:
                self._send_json(
                    HTTPStatus.NOT_FOUND, {"error": "Artikel tidak ditemukan."}
                )
                return
            image_url = (
                str(payload["image_url"]).strip()
                if "image_url" in payload
                else (existing["image_url"] if "image_url" in existing.keys() else "")
            )
            conn.execute(
                """
                UPDATE blog_posts
                SET title = ?, category = ?, mountain_name = ?, author = ?,
                    summary = ?, content = ?, image_url = ?, is_published = ?, updated_at = ?
                WHERE id = ?
                """,
                (
                    str(payload["title"]).strip(),
                    str(payload["category"]).strip(),
                    str(payload.get("mountain_name") or "Umum").strip(),
                    str(payload.get("author") or existing["author"]).strip(),
                    str(payload["summary"]).strip(),
                    str(payload["content"]).strip(),
                    image_url,
                    is_published,
                    now,
                    post_id,
                ),
            )
            updated = conn.execute(
                "SELECT * FROM blog_posts WHERE id = ?", (post_id,)
            ).fetchone()
        self._send_json(HTTPStatus.OK, _blog_row_to_dict(updated))

    def do_DELETE(self) -> None:
        path = urlparse(self.path).path
        post_match = re.fullmatch(r"/api/admin/posts/([^/]+)", path)
        map_match = re.fullmatch(r"/api/admin/maps/([^/]+)", path)
        prod_match = re.fullmatch(r"/api/admin/products/([^/]+)", path)
        quote_match = re.fullmatch(r"/api/admin/quotes/([^/]+)", path)
        surv_match = re.fullmatch(r"/api/admin/survival/([^/]+)", path)
        quiz_match = re.fullmatch(r"/api/admin/quiz/([^/]+)", path)
        attempt_match = re.fullmatch(r"/api/admin/quiz-attempts/([^/]+)", path)
        if not post_match and not map_match and not prod_match and not quote_match and not surv_match and not quiz_match and not attempt_match:
            self._send_json(HTTPStatus.NOT_FOUND, {"error": "Endpoint tidak ditemukan."})
            return
        if not self._require_admin():
            return

        with open_db(self.db_path) as conn:
            if attempt_match:
                aid = attempt_match.group(1)
                cur = conn.execute("DELETE FROM quiz_attempts WHERE id = ?", (aid,))
                if cur.rowcount == 0:
                    self._send_json(HTTPStatus.NOT_FOUND, {"error": "Data peserta tidak ditemukan."})
                    return
                _log_admin_action(conn, "Hapus Peserta Kuis", aid)
                self._send_json(HTTPStatus.OK, {"deleted": aid})
                return
            if quiz_match:
                qid = quiz_match.group(1)
                cur = conn.execute("DELETE FROM quiz_questions WHERE id = ?", (qid,))
                if cur.rowcount == 0:
                    self._send_json(HTTPStatus.NOT_FOUND, {"error": "Soal kuis tidak ditemukan."})
                    return
                _log_admin_action(conn, "Hapus Soal Kuis", qid)
                self._send_json(HTTPStatus.OK, {"deleted": qid})
                return
            if quote_match:
                qid = quote_match.group(1)
                cur = conn.execute("DELETE FROM nature_quotes WHERE id = ?", (qid,))
                if cur.rowcount == 0:
                    self._send_json(HTTPStatus.NOT_FOUND, {"error": "Kata alam tidak ditemukan."})
                    return
                self._send_json(HTTPStatus.OK, {"deleted": qid})
                return
            if surv_match:
                sid = surv_match.group(1)
                cur = conn.execute("DELETE FROM survival_guides WHERE id = ?", (sid,))
                if cur.rowcount == 0:
                    self._send_json(HTTPStatus.NOT_FOUND, {"error": "Panduan tidak ditemukan."})
                    return
                self._send_json(HTTPStatus.OK, {"deleted": sid})
                return
            if prod_match:
                prod_id = prod_match.group(1)
                cur = conn.execute(
                    "DELETE FROM outdoor_products WHERE id = ?", (prod_id,)
                )
                if cur.rowcount == 0:
                    self._send_json(
                        HTTPStatus.NOT_FOUND, {"error": "Produk tidak ditemukan."}
                    )
                    return
                self._send_json(HTTPStatus.OK, {"deleted": prod_id})
                return
            if post_match:
                post_id = post_match.group(1)
                cur = conn.execute("DELETE FROM blog_posts WHERE id = ?", (post_id,))
                if cur.rowcount == 0:
                    self._send_json(
                        HTTPStatus.NOT_FOUND, {"error": "Artikel tidak ditemukan."}
                    )
                    return
                self._send_json(HTTPStatus.OK, {"deleted": post_id})
                return

            map_id = map_match.group(1)  # type: ignore[union-attr]
            cur = conn.execute("DELETE FROM hiking_maps WHERE id = ?", (map_id,))
            if cur.rowcount == 0:
                self._send_json(
                    HTTPStatus.NOT_FOUND, {"error": "Peta tidak ditemukan."}
                )
                return
            self._send_json(HTTPStatus.OK, {"deleted": map_id})


def run_server(host: str = "0.0.0.0", port: int = 8080, db_path: Path = DEFAULT_DB_PATH) -> None:
    init_db(db_path)
    HikingMapsHandler.db_path = db_path
    server = ThreadingHTTPServer((host, port), HikingMapsHandler)
    print(f"Satu Elevasi Web Portal berjalan di http://{host}:{port}")
    server.serve_forever()


if __name__ == "__main__":
    port = int(os.environ.get("PORT", "8080"))
    db_path = Path(os.environ.get("DB_PATH", str(DEFAULT_DB_PATH)))
    run_server(port=port, db_path=db_path)
