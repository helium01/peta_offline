# Peta Gunung Indonesia (`peta_offline`)

Aplikasi Android (Flutter) dan Portal Web untuk memetakan gunung di Indonesia, titik koordinat setiap pos pendakian, menyimpan peta secara lokal, serta mengunggah dan mengunduh jalur pendakian.

## Struktur Proyek

* `android_app/` — Aplikasi Android berbasis **Flutter** (`flutter_map`, `latlong2`, `shared_preferences`, `url_launcher`, `http`)
* `web_portal/` — Portal Web & REST API berbasis **Python 3** (`http.server`, `sqlite3`, Leaflet.js)

## Fitur Utama

### Aplikasi Android (`android_app`)
* **Peta Interaktif:** Peta OpenStreetMap & Topografi (OpenTopoMap) dengan penanda gunung di Indonesia.
* **Pemetaan Jalur & Pos:** Menampilkan garis jalur pendakian dan titik koordinat setiap pos (**Basecamp**, **Pos**, **Area Camp**, **Sumber Air**, **Puncak**).
* **Peta Tersimpan (Offline Lokal):** Simpan gunung favorit dan pos kustom secara permanen di perangkat.
* **Buka di Google Maps:** Buka titik pos atau rute lengkap Basecamp–Puncak langsung di Google Maps.
* **Sinkronisasi Web Komunitas:** Unduh peta dari portal web atau unggah jalur langsung dari Android.

### Portal Web (`web_portal`)
* **Upload Peta:** Unggah melalui file `.gpx`, `.geojson`, `.json`, form manual, atau klik langsung di peta.
* **Download Peta:** Unduh jalur pendakian dalam format **GPX**, **GeoJSON**, atau **JSON**.
* **Pratinjau & Google Maps:** Lihat jalur di peta Leaflet dan buka rute di Google Maps.

## Menjalankan Portal Web

```bash
cd web_portal
python3 server.py
```
Akses di browser: `http://localhost:8080`

Menjalankan pengujian web:
```bash
cd web_portal
python3 -m unittest -v test_server.py
```

## Menjalankan & Build Aplikasi Android

```bash
cd android_app
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```
