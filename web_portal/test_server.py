import json
import os
import tempfile
import threading
import unittest
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer
from pathlib import Path

from server import HikingMapsHandler, init_db


class WebPortalTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        os.environ["ADMIN_EMAIL"] = "test-admin@example.com"
        os.environ["ADMIN_PASSWORD"] = "TestPass123!"
        cls.temp_dir = tempfile.TemporaryDirectory()
        cls.db_path = Path(cls.temp_dir.name) / "test_maps.db"
        init_db(cls.db_path)
        HikingMapsHandler.db_path = cls.db_path
        cls.server = ThreadingHTTPServer(("127.0.0.1", 0), HikingMapsHandler)
        cls.port = cls.server.server_address[1]
        cls.base_url = f"http://127.0.0.1:{cls.port}"
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()

    @classmethod
    def tearDownClass(cls) -> None:
        cls.server.shutdown()
        cls.server.server_close()
        cls.temp_dir.cleanup()

    def test_homepage_and_seeded_maps(self) -> None:
        with urllib.request.urlopen(f"{self.base_url}/") as resp:
            self.assertEqual(resp.status, 200)
            body = resp.read().decode("utf-8")
            self.assertIn("Satu Elevasi", body)

        with urllib.request.urlopen(f"{self.base_url}/api/maps") as resp:
            self.assertEqual(resp.status, 200)
            data = json.loads(resp.read().decode("utf-8"))
            self.assertGreaterEqual(len(data["maps"]), 2)

    def test_upload_and_download_formats(self) -> None:
        payload = {
            "mountain_name": "Gunung Sindoro",
            "province": "Jawa Tengah",
            "island": "Jawa",
            "elevation_mdpl": 3153,
            "trail_name": "Jalur Kledung",
            "difficulty": "Sedang",
            "uploader_name": "Tester",
            "description": "Jalur pendakian via Kledung.",
            "posts": [
                {
                    "name": "Basecamp Kledung",
                    "elevationMdpl": 1400,
                    "latitude": -7.3395,
                    "longitude": 110.0256,
                    "type": "basecamp",
                },
                {
                    "name": "Puncak Sindoro",
                    "elevationMdpl": 3153,
                    "latitude": -7.3005,
                    "longitude": 109.9922,
                    "type": "summit",
                },
            ],
        }
        req = urllib.request.Request(
            f"{self.base_url}/api/maps",
            data=json.dumps(payload).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(req) as resp:
            self.assertEqual(resp.status, 201)
            created = json.loads(resp.read().decode("utf-8"))
            map_id = created["id"]
            self.assertEqual(created["mountain_name"], "Gunung Sindoro")

        for fmt, expected_text in [
            ("json", "Gunung Sindoro"),
            ("gpx", "<gpx "),
            ("geojson", '"FeatureCollection"'),
        ]:
            with urllib.request.urlopen(
                f"{self.base_url}/api/maps/{map_id}/download?format={fmt}"
            ) as resp:
                self.assertEqual(resp.status, 200)
                text = resp.read().decode("utf-8")
                self.assertIn(expected_text, text)

        with urllib.request.urlopen(f"{self.base_url}/api/maps/{map_id}") as resp:
            detail = json.loads(resp.read().decode("utf-8"))
            self.assertEqual(detail["download_count"], 3)

    def test_blog_posts_and_admin_crud(self) -> None:
        # Cek artikel awal yang sudah di-seed
        with urllib.request.urlopen(f"{self.base_url}/api/posts") as resp:
            self.assertEqual(resp.status, 200)
            data = json.loads(resp.read().decode("utf-8"))
            self.assertGreaterEqual(len(data["posts"]), 4)

        # Login gagal dengan email/password salah
        bad_login = urllib.request.Request(
            f"{self.base_url}/api/admin/login",
            data=json.dumps({"email": "salah@example.com", "password": "salah"}).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with self.assertRaises(urllib.error.HTTPError) as ctx:
            urllib.request.urlopen(bad_login)
        self.assertEqual(ctx.exception.code, 401)

        # Login berhasil dengan email & password admin
        good_login = urllib.request.Request(
            f"{self.base_url}/api/admin/login",
            data=json.dumps({"email": "test-admin@example.com", "password": "TestPass123!"}).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(good_login) as resp:
            self.assertEqual(resp.status, 200)
            token = json.loads(resp.read().decode("utf-8"))["token"]

        auth_headers = {
            "Content-Type": "application/json",
            "Authorization": f"Bearer {token}",
        }

        # Buat artikel baru lewat endpoint admin
        create_req = urllib.request.Request(
            f"{self.base_url}/api/admin/posts",
            data=json.dumps(
                {
                    "title": "Info Jalur Gunung Lawu",
                    "category": "Info Basecamp",
                    "mountain_name": "Gunung Lawu",
                    "author": "Admin",
                    "summary": "Ringkasan basecamp Cemoro Sewu & Candi Cetho.",
                    "content": "Detail jalur pendakian Gunung Lawu.",
                    "is_published": True,
                }
            ).encode("utf-8"),
            headers=auth_headers,
            method="POST",
        )
        with urllib.request.urlopen(create_req) as resp:
            self.assertEqual(resp.status, 201)
            created = json.loads(resp.read().decode("utf-8"))
            post_id = created["id"]

        # Update artikel
        update_req = urllib.request.Request(
            f"{self.base_url}/api/admin/posts/{post_id}",
            data=json.dumps(
                {
                    "title": "Info Jalur Gunung Lawu (Update)",
                    "category": "Info Basecamp",
                    "mountain_name": "Gunung Lawu",
                    "summary": "Ringkasan diperbarui.",
                    "content": "Konten diperbarui.",
                    "is_published": True,
                }
            ).encode("utf-8"),
            headers=auth_headers,
            method="PUT",
        )
        with urllib.request.urlopen(update_req) as resp:
            self.assertEqual(resp.status, 200)
            updated = json.loads(resp.read().decode("utf-8"))
            self.assertIn("(Update)", updated["title"])

        # Cek statistik admin
        stats_req = urllib.request.Request(
            f"{self.base_url}/api/admin/stats",
            headers={"Authorization": f"Bearer {token}"},
        )
        with urllib.request.urlopen(stats_req) as resp:
            self.assertEqual(resp.status, 200)
            stats = json.loads(resp.read().decode("utf-8"))
            self.assertGreaterEqual(stats["published_posts"], 5)

        # Hapus artikel
        del_req = urllib.request.Request(
            f"{self.base_url}/api/admin/posts/{post_id}",
            headers={"Authorization": f"Bearer {token}"},
            method="DELETE",
        )
        with urllib.request.urlopen(del_req) as resp:
            self.assertEqual(resp.status, 200)

    def test_outdoor_products_and_admin_crud(self) -> None:
        with urllib.request.urlopen(f"{self.base_url}/api/products") as resp:
            self.assertEqual(resp.status, 200)
            data = json.loads(resp.read().decode("utf-8"))
            self.assertGreaterEqual(len(data["products"]), 6)
            first_id = data["products"][0]["id"]

        # Uji click tracker redirect (/api/products/<id>/go) tanpa follow redirect
        class NoRedirect(urllib.request.HTTPRedirectHandler):
            def redirect_request(self, req, fp, code, msg, headers, newurl):
                return None

        opener = urllib.request.build_opener(NoRedirect)
        with self.assertRaises(urllib.error.HTTPError) as go_ctx:
            opener.open(f"{self.base_url}/api/products/{first_id}/go?platform=tiktok")
        self.assertEqual(go_ctx.exception.code, 302)
        with urllib.request.urlopen(f"{self.base_url}/api/products") as resp:
            updated = json.loads(resp.read().decode("utf-8"))["products"]
            matched = [p for p in updated if p["id"] == first_id][0]
            self.assertGreaterEqual(matched["click_count"], 1)

        login_req = urllib.request.Request(
            f"{self.base_url}/api/admin/login",
            data=json.dumps({"email": "test-admin@example.com", "password": "TestPass123!"}).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(login_req) as resp:
            token = json.loads(resp.read().decode("utf-8"))["token"]

        auth_headers = {
            "Content-Type": "application/json",
            "Authorization": f"Bearer {token}",
        }
        create_req = urllib.request.Request(
            f"{self.base_url}/api/admin/products",
            data=json.dumps(
                {
                    "name": "Carrier 60L Gunung",
                    "category": "Sepatu & Tas",
                    "price_label": "Rp 550.000",
                    "description": "Tas gunung 60L dengan backsystem nyaman.",
                    "shopee_url": "https://shopee.co.id/search?keyword=carrier+60l",
                    "tiktok_url": "https://www.tiktok.com/search?q=carrier+60l",
                    "is_active": True,
                }
            ).encode("utf-8"),
            headers=auth_headers,
            method="POST",
        )
        with urllib.request.urlopen(create_req) as resp:
            self.assertEqual(resp.status, 201)
            prod_id = json.loads(resp.read().decode("utf-8"))["id"]

        del_req = urllib.request.Request(
            f"{self.base_url}/api/admin/products/{prod_id}",
            headers={"Authorization": f"Bearer {token}"},
            method="DELETE",
        )
        with urllib.request.urlopen(del_req) as resp:
            self.assertEqual(resp.status, 200)

        # Bulk import CSV (comma & semicolon, plus 1 invalid row)
        csv_body = (
            "nama,kategori,harga,deskripsi,tiktok\n"
            "Matras Foil Camping,Tenda & Tidur,Rp 45.000,Alas tidur hangat,https://vt.tokopedia.com/t/test1\n"
            "Baris Tanpa Link,Sepatu & Tas,Rp 50.000,Harus gagal,\n"
        )
        imp_req = urllib.request.Request(
            f"{self.base_url}/api/admin/products/import-csv",
            data=json.dumps({"csv": csv_body}).encode("utf-8"),
            headers={
                "Content-Type": "application/json",
                "Authorization": f"Bearer {token}",
            },
            method="POST",
        )
        with urllib.request.urlopen(imp_req) as resp:
            self.assertEqual(resp.status, 201)
            imp_res = json.loads(resp.read().decode("utf-8"))
            self.assertEqual(imp_res["imported"], 1)
            self.assertEqual(imp_res["skipped"], 1)
            self.assertEqual(imp_res["products"][0]["name"], "Matras Foil Camping")

    def test_seo_routes_and_meta_injection(self) -> None:
        with urllib.request.urlopen(f"{self.base_url}/robots.txt") as resp:
            self.assertEqual(resp.status, 200)
            robots = resp.read().decode("utf-8")
            self.assertIn("Sitemap:", robots)
            self.assertIn("/sitemap.xml", robots)

        with urllib.request.urlopen(f"{self.base_url}/sitemap.xml") as resp:
            self.assertEqual(resp.status, 200)
            sitemap = resp.read().decode("utf-8")
            self.assertIn("<urlset", sitemap)
            self.assertIn("/gunung/semeru-ranupani", sitemap)

        with urllib.request.urlopen(f"{self.base_url}/gunung/semeru-ranupani") as resp:
            self.assertEqual(resp.status, 200)
            page = resp.read().decode("utf-8")
            self.assertIn("Gunung Semeru", page)
            self.assertIn('property="og:title"', page)
            self.assertIn('"@type": "TouristAttraction"', page)
            self.assertIn('"@type": "FAQPage"', page)
            self.assertIn('"@type": "BreadcrumbList"', page)

        # Uji konfigurasi Google AdSense, /ads.txt, dan injeksi script
        login_req = urllib.request.Request(
            f"{self.base_url}/api/admin/login",
            data=json.dumps({"email": "test-admin@example.com", "password": "TestPass123!"}).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(login_req) as resp:
            token = json.loads(resp.read().decode("utf-8"))["token"]

        ads_req = urllib.request.Request(
            f"{self.base_url}/api/admin/adsense",
            data=json.dumps({
                "enabled": True,
                "client_id": "ca-pub-1234567890123456",
                "slot_home": "1111111111",
            }).encode("utf-8"),
            headers={"Content-Type": "application/json", "Authorization": f"Bearer {token}"},
            method="POST",
        )
        with urllib.request.urlopen(ads_req) as resp:
            self.assertEqual(resp.status, 200)

        with urllib.request.urlopen(f"{self.base_url}/ads.txt") as resp:
            ads_txt = resp.read().decode("utf-8")
            self.assertIn("pub-1234567890123456", ads_txt)

        with urllib.request.urlopen(f"{self.base_url}/") as resp:
            home = resp.read().decode("utf-8")
            self.assertIn("googlesyndication.com/pagead/js/adsbygoogle.js?client=ca-pub-1234567890123456", home)

        # Uji HEAD request (dibutuhkan crawler Google AdSense)
        for head_path in ["/", "/ads.txt", "/privasi", "/tentang", "/kontak", "/disclaimer"]:
            head_req = urllib.request.Request(f"{self.base_url}{head_path}", method="HEAD")
            with urllib.request.urlopen(head_req) as resp:
                self.assertEqual(resp.status, 200)


if __name__ == "__main__":
    unittest.main()
