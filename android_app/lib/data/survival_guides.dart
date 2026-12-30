import 'package:flutter/material.dart';

class SurvivalGuideTopic {
  const SurvivalGuideTopic({
    required this.id,
    required this.category,
    required this.title,
    required this.summary,
    required this.severityLabel,
    required this.color,
    required this.icon,
    required this.steps,
    required this.warnings,
    this.recommendedProductIds = const [],
    this.stepVisualIds = const [],
    this.youtubeVideoId,
  });

  final String id;
  final String category;
  final String title;
  final String summary;
  final String severityLabel;
  final Color color;
  final IconData icon;
  final List<String> steps;
  final List<String> warnings;
  final List<String> recommendedProductIds;
  final List<String> stepVisualIds;
  final String? youtubeVideoId;
}

class ChecklistCategory {
  const ChecklistCategory({
    required this.title,
    required this.icon,
    required this.items,
  });

  final String title;
  final IconData icon;
  final List<String> items;
}

const List<SurvivalGuideTopic> survivalGuideTopics = [
  SurvivalGuideTopic(
    id: 'stop-lost',
    category: 'Navigasi',
    title: 'Tersesat di Jalur (Metode S.T.O.P)',
    summary:
        'Langkah krusial saat kehilangan jejak jalur atau kabut tebal agar tidak semakin menjauh dari rute aman.',
    severityLabel: 'Darurat Tinggi',
    color: Color(0xFFC62828),
    icon: Icons.explore_off_rounded,
    steps: [
      'S (Stop): Berhenti segera begitu sadar jalur tidak jelas. Jangan panik dan jangan terus berjalan menebak-nebak arah.',
      'T (Think): Tenangkan diri, ingat kembali tanda jalur terakhir (pita penanda, persimpangan, atau pos terakhir) dan cek sisa air/baterai.',
      'O (Observe): Amati sekitar dengan cermat. Dengarkan suara aliran air, lihat tanda jejak, dan cek koordinat GPS/kompas di peta offline.',
      'P (Plan): Putuskan apakah kembali ke titik aman terakhir (jika masih terlihat jelas) atau bertahan di tempat terbuka yang aman sambil memberi sinyal.',
      'Gunakan peluit darurat dengan pola SOS (3 tiupan pendek, 3 panjang, 3 pendek) dan nyalakan headlamp saat gelap.',
    ],
    warnings: [
      'Jangan turun mengikuti aliran sungai secara membabi buta karena sering berujung tebing atau air terjun curam.',
      'Jangan berpencar dari rombongan; tetap bersama dalam satu titik.',
    ],
    recommendedProductIds: ['headlamp-led-outdoor', 'jaket-gunung-waterproof'],
    stepVisualIds: ['surv-stop'],
    youtubeVideoId: 'ujFt0DJYo9w',
  ),
  SurvivalGuideTopic(
    id: 'hypothermia',
    category: 'Cuaca & Medis',
    title: 'Mengatasi Hipotermia',
    summary:
        'Penurunan suhu tubuh di bawah 35°C akibat hujan, angin kencang (windchill), dan pakaian basah.',
    severityLabel: 'Kritis',
    color: Color(0xFF1565C0),
    icon: Icons.ac_unit_rounded,
    steps: [
      'Segera pindahkan korban ke tempat terlindung dari angin dan hujan (tenda atau bivak).',
      'Lepas seluruh pakaian yang basah dan ganti dengan pakaian kering berlapis (base layer, fleece/mid layer, jaket tahan angin).',
      'Masukkan korban ke dalam sleeping bag kering, lapisi bawahnya dengan matras agar tidak menyentuh tanah dingin.',
      'Berikan minuman hangat manis (teh hangat, jahe, atau gula merah) jika korban masih sadar penuh.',
      'Kompres hangat (botol berisi air hangat dibungkus kain) di area leher, ketiak, dan selangkangan.',
    ],
    warnings: [
      'Jangan menggosok tubuh korban dengan kasar atau memberi minuman beralkohol.',
      'Jangan memaksa korban minum jika kesadarannya mulai menurun.',
    ],
    recommendedProductIds: ['sleeping-bag-polar', 'jaket-gunung-waterproof', 'kompor-windproof-nesting'],
    stepVisualIds: ['layer-1'],
    youtubeVideoId: 'tIR37BIuppM',
  ),
  SurvivalGuideTopic(
    id: 'shelter-bivak',
    category: 'Shelter',
    title: 'Membuat Bivak & Memilih Lokasi Camp',
    summary:
        'Cara mendirikan perlindungan darurat saat terjebak badai atau kemalaman sebelum mencapai pos.',
    severityLabel: 'Penting',
    color: Color(0xFF2E7D32),
    icon: Icons.cabin_rounded,
    steps: [
      'Pilih lahan datar yang agak tinggi, terlindung dari angin puncak, serta jauh dari tebing rapuh dan pohon mati.',
      'Gunakan ponco, flysheet, atau emergency blanket yang diikat ke batang pohon kokoh dengan kemiringan agar air hujan mengalir.',
      'Buat parit kecil di sekeliling bivak/tenda untuk mengalirkan air hujan agar tidak menggenangi alas tidur.',
      'Gunakan dedaunan kering, tas carier kosong, atau matras sebagai alas isolasi dari dinginnya tanah.',
    ],
    warnings: [
      'Hindari mendirikan tenda di dasar lembah atau bantaran sungai kering karena berisiko banjir bandang.',
      'Jangan mendirikan tenda tepat di bawah pohon berakar dangkal atau ranting kering saat angin kencang.',
    ],
    recommendedProductIds: ['tenda-dome-2-3p', 'sleeping-bag-polar'],
    stepVisualIds: ['tent-1', 'tent-4', 'tent-5', 'tent-3'],
    youtubeVideoId: '4wH3cFhvzng',
  ),
  SurvivalGuideTopic(
    id: 'water-food',
    category: 'Logistik',
    title: 'Mencari & Memurnikan Air Darurat',
    summary:
        'Tubuh hanya bertahan 2–3 hari tanpa air. Pastikan air gunung aman sebelum diminum.',
    severityLabel: 'Penting',
    color: Color(0xFF00838F),
    icon: Icons.water_drop_rounded,
    steps: [
      'Cari sumber air mengalir di cekungan lembah, mata air di bebatuan, atau embun di dedaunan pada pagi hari.',
      'Saring air keruh menggunakan kain bersih atau tisu sebelum direbus.',
      'Rebus air hingga mendidih penuh minimal 1–3 menit untuk membunuh bakteri dan parasit.',
      'Jika tidak ada kompor, gunakan tablet penjernih air (chlorine dioxide) sesuai dosis atau kumpulkan air hujan langsung dengan flysheet.',
    ],
    warnings: [
      'Hindari meminum air tergenang atau air dari kawah belerang aktif yang berbau menyengat.',
      'Jangan memakan tumbuhan/jamur liar jika tidak benar-benar yakin aman dikonsumsi.',
    ],
    recommendedProductIds: ['kompor-windproof-nesting'],
    stepVisualIds: ['stove-1', 'stove-1', 'stove-1', 'stove-1'],
    youtubeVideoId: '2ZSEl23pABU',
  ),
  SurvivalGuideTopic(
    id: 'ams',
    category: 'Cuaca & Medis',
    title: 'Penyakit Ketinggian (AMS)',
    summary:
        'Gejala kekurangan oksigen di atas 2.500 mdpl seperti sakit kepala hebat, mual, pusing, dan lemas.',
    severityLabel: 'Waspada',
    color: Color(0xFFEF6C00),
    icon: Icons.monitor_heart_rounded,
    steps: [
      'Atur ritme jalan perlahan (slow & steady) dan lakukan aklimatisasi di pos camp sebelum summit attack.',
      'Minum air putih secara berkala (3–4 liter/hari) dan konsumsi karbohidrat ringan.',
      'Jika muncul sakit kepala ringan dan mual, hentikan pendakian dan beristirahat di ketinggian yang sama.',
      'Jika gejala memburuk (linglung, sesak saat diam, jalan sempoyongan), segera turun ke elevasi lebih rendah minimal 500 meter.',
    ],
    warnings: [
      'Jangan pernah memaksakan naik lebih tinggi saat gejala AMS sudah muncul.',
      'Obat pereda nyeri hanya menutupi gejala, bukan menyembuhkan kekurangan oksigen.',
    ],
    recommendedProductIds: ['sleeping-bag-polar', 'jaket-gunung-waterproof'],
  ),
  SurvivalGuideTopic(
    id: 'first-aid',
    category: 'Cuaca & Medis',
    title: 'Pertolongan Cedera, Kram & Satwa',
    summary:
        'Penanganan cepat terkilir, luka terbuka, dan gangguan satwa liar di jalur hutan tropis.',
    severityLabel: 'Praktis',
    color: Color(0xFF6A1B9A),
    icon: Icons.medical_services_rounded,
    steps: [
      'Terkilir (Metode RICE): Rest (istirahatkan), Ice (kompres air dingin), Compression (balut perban elastis), Elevation (tinggikan kaki).',
      'Luka lecet/terbuka: Bersihkan dengan air bersih/NaCl, beri antiseptik (povidone iodine), dan tutup kasa steril.',
      'Pacet/lintah: Jangan ditarik paksa; tetesi air tembakau, garam, atau alkohol agar lepas sendiri.',
      'Simpan logistik berbau tajam di dalam wadah tertutup rapat di dalam tenda agar tidak mengundang babi hutan atau monyet.',
    ],
    warnings: [
      'Jika terjadi patah tulang atau cedera kepala, jangan pindahkan korban tanpa bidai yang stabil—hubungi tim SAR/basecamp.',
    ],
    recommendedProductIds: ['sepatu-hiking-grip', 'headlamp-led-outdoor'],
  ),
  SurvivalGuideTopic(
    id: 'pitch-dome-tent',
    category: 'Tips & Trik',
    title: 'Cara Memasang Tenda Dome Tahan Badai',
    summary:
        'Langkah memasang tenda dome double-layer agar kokoh menghadapi angin kencang dan tidak bocor saat hujan.',
    severityLabel: 'Tips & Trik',
    color: Color(0xFF047857),
    icon: Icons.holiday_village_rounded,
    steps: [
      'Bersihkan lahan dari batu tajam dan ranting, lalu bentangkan footprint/alas tenda dengan arah pintu membelakangi arah angin.',
      'Bentangkan inner tenda, masukkan dua frame utama secara menyilang (bentuk X) dan kunci ujungnya ke pin/ring di keempat sudut.',
      'Pasang klip/pengait inner ke rangka frame secara merata dari bawah ke atas hingga tenda berdiri tegak.',
      'Pasang outer layer (rainfly), pastikan ada celah ventilasi antara inner dan outer agar embun/kondensasi tidak menetes ke dalam.',
      'Tancapkan pasak di semua sudut dengan kemiringan 45° menjauhi tenda, lalu tarik tali pengencang (guyline) agar kain outer kencang dan air hujan langsung meluncur.',
    ],
    warnings: [
      'Jangan memaksa menekuk frame fiberglass terlalu tajam saat dingin agar tidak pecah.',
      'Selalu gali parit kecil di sekeliling tenda jika hujan deras agar air tidak menggenang di bawah alas.',
    ],
    recommendedProductIds: ['tenda-dome-2-3p', 'sleeping-bag-polar'],
    stepVisualIds: ['tent-1', 'tent-2', 'tent-3', 'tent-4', 'tent-5'],
    youtubeVideoId: '4wH3cFhvzng',
  ),
  SurvivalGuideTopic(
    id: 'packing-carrier',
    category: 'Tips & Trik',
    title: 'Teknik Packing Tas Carrier Anti Basah',
    summary:
        'Distribusi beban yang benar agar bahu dan pinggang tidak cepat pegal serta isi tas tetap kering saat hujan.',
    severityLabel: 'Tips & Trik',
    color: Color(0xFF0284C7),
    icon: Icons.backpack_rounded,
    steps: [
      'Lapisi bagian dalam tas carrier dengan trash bag besar atau dry bag sebelum memasukkan barang.',
      'Zona Bawah (Ringan): Masukkan sleeping bag, matras gulung, dan pakaian tidur kering.',
      'Zona Tengah (Berat, menempel punggung): Masukkan tenda, air minum, logistik kaleng/beras, dan peralatan masak agar pusat gravitasi sejajar punggung.',
      'Zona Atas / Top Lid (Cepat diakses): Simpan jas hujan/ponco, headlamp, P3K, camilan, dan tisu.',
      'Kencangkan tali kompresi samping dan atur hip-belt agar 70% beban bertumpu pada pinggul, bukan bahu.',
    ],
    warnings: [
      'Hindari menggantung barang berat (seperti nesting atau botol air penuh) di luar tas karena membuat langkah tidak seimbang.',
    ],
    recommendedProductIds: ['jaket-gunung-waterproof', 'tenda-dome-2-3p', 'headlamp-led-outdoor'],
    stepVisualIds: ['pack-1', 'pack-1', 'pack-1', 'pack-1', 'pack-1'],
    youtubeVideoId: 'PinxaElioeU',
  ),
  SurvivalGuideTopic(
    id: 'safe-cooking-stove',
    category: 'Tips & Trik',
    title: 'Memasak Aman dengan Kompor Portable',
    summary:
        'Cara menyalakan kompor gunung secara aman dan mencegah keracunan karbon monoksida.',
    severityLabel: 'Tips & Trik',
    color: Color(0xFFD97706),
    icon: Icons.local_fire_department_rounded,
    steps: [
      'Letakkan kompor di permukaan datar dan stabil; pasang pelindung angin (windshield) di sekelilingnya.',
      'Periksa karet seal tabung gas sebelum dipasang agar tidak ada kebocoran gas.',
      'Masak di area vestibule (teras tenda) dengan pintu terbuka lebar atau di luar tenda saat cuaca tenang.',
      'Setelah selesai, tutup katup gas rapat dan tunggu kompor dingin sebelum dilepas dan disimpan.',
    ],
    warnings: [
      'DILARANG keras menyalakan kompor di dalam tenda yang tertutup rapat karena berisiko kebakaran dan keracunan gas karbon monoksida (CO).',
    ],
    recommendedProductIds: ['kompor-windproof-nesting'],
    stepVisualIds: ['stove-1', 'stove-1', 'stove-1', 'stove-1'],
    youtubeVideoId: '2ZSEl23pABU',
  ),
  SurvivalGuideTopic(
    id: 'layering-rhythm',
    category: 'Tips & Trik',
    title: 'Sistem 3 Lapis Pakaian & Ritme Jalan',
    summary:
        'Menjaga suhu tubuh tetap stabil saat menanjak di hutan lembap maupun saat summit attack dingin.',
    severityLabel: 'Tips & Trik',
    color: Color(0xFF4F46E5),
    icon: Icons.layers_rounded,
    steps: [
      'Base Layer: Gunakan bahan quick-dry (polyester/merino) yang cepat mengeringkan keringat.',
      'Mid Layer: Gunakan jaket fleece atau down saat beristirahat di pos atau suhu mulai turun.',
      'Outer Layer: Gunakan jaket windproof/waterproof untuk menahan angin puncak dan hujan.',
      'Atur ritme langkah pendek tapi konsisten (rest-step) dan tarik napas dalam melalui hidung agar tidak cepat kehabisan napas.',
    ],
    warnings: [
      'Hindari memakai pakaian berbahan katun (kaos/jeans) karena menyerap keringat dan memicu hipotermia.',
    ],
    recommendedProductIds: ['jaket-gunung-waterproof', 'sepatu-hiking-grip'],
    stepVisualIds: ['layer-1', 'layer-1', 'layer-1', 'layer-1'],
    youtubeVideoId: '5x-UgXVg4C0',
  ),
  SurvivalGuideTopic(
    id: 'simpul-tali',
    category: 'Tips & Trik',
    title: 'Semua Jenis Simpul Tali Temali Pendakian',
    summary:
        'Panduan lengkap simpul wajib di gunung: Simpul Mati, Pangkal, Tiang, Delapan, Nelayan Ganda, Prusik, dan Jangkar.',
    severityLabel: 'Tips & Trik',
    color: Color(0xFFB45309),
    icon: Icons.cable_rounded,
    steps: [
      'Simpul Mati (Square Knot): Menyambung dua tali sama besar dan mengikat perban/mitela P3K agar tidak melorot.',
      'Simpul Pangkal (Clove Hitch): Mengawali dan mengakhiri ikatan pada batang pohon/tiang saat membuat bivak atau tali jemuran.',
      'Simpul Tiang (Bowline): Membuat mata tali (loop) yang tidak mengencang sendiri dan tetap mudah dibuka meski setelah menahan beban berat.',
      'Simpul Delapan (Figure-Eight Loop): Simpul pengaman utama pendakian/panjat tebing yang sangat kuat dan mudah dicek secara visual.',
      'Simpul Nelayan Ganda (Double Fisherman): Menyambung dua tali licin (paracord/prusik) secara kuat dan permanen.',
      'Simpul Prusik & Taut-Line Hitch: Simpul geser untuk mengencangkan tali guyline tenda/flysheet agar panjangnya bisa disetel ulang.',
      'Simpul Jangkar (Cow Hitch): Mengikat tali dengan cepat ke ring pasak tenda, carabiner, atau tongkat.',
    ],
    warnings: [
      'Jangan gunakan Simpul Mati untuk menahan beban berat/panjat tebing karena bisa bergeser atau macet; gunakan Simpul Delapan atau Nelayan Ganda.',
      'Selalu sisakan ekor tali minimal 5–10 cm pada setiap simpul agar tidak terlepas saat tali tegang.',
    ],
    recommendedProductIds: ['tenda-dome-2-3p', 'jaket-gunung-waterproof'],
    stepVisualIds: [
      'knot-loop',
      'knot-hitch',
      'knot-loop',
      'knot-loop',
      'knot-loop',
      'knot-hitch',
      'knot-hitch',
    ],
    youtubeVideoId: 'uAMxc2De1cI',
  ),
  SurvivalGuideTopic(
    id: 'ikatan-tali',
    category: 'Tips & Trik',
    title: 'Semua Jenis Ikatan & Tali Temali Bivak (Lashing)',
    summary:
        'Teknik mengikat kayu/tongkat untuk rangka bivak darurat, jemuran, tandu, dan pengencang flysheet.',
    severityLabel: 'Tips & Trik',
    color: Color(0xFF065F46),
    icon: Icons.architecture_rounded,
    steps: [
      'Ikatan Palang (Square Lashing): Mengikat dua kayu bersilangan tegak lurus (90°), diawali & diakhiri Simpul Pangkal pada tiang vertikal.',
      'Ikatan Silang (Diagonal Lashing): Mengikat dua kayu bersilangan miring (bentuk X) agar rangka bivak atau tandu darurat tidak goyah.',
      'Ikatan Canggah / Sambung Tongkat (Shear/Round Lashing): Menyambung dua tongkat sejajar agar lebih panjang untuk tiang flysheet.',
      'Ikatan Kaki Tiga (Tripod Lashing): Mengikat tiga batang kayu sekaligus dengan lilitan angka 8 untuk membuat tripod gantung alat masak/lampu camp.',
      'Ikatan Pengencang Flysheet (Trucker’s Hitch): Sistem katrol sederhana dari tali untuk menarik flysheet hingga kencang maksimal.',
    ],
    warnings: [
      'Selalu buat lilitan pengunci (frapping) di antara dua kayu pada setiap ikatan palang/silang agar ikatan tidak kendur.',
      'Gunakan tali paracord atau tali prusik berdiameter minimal 3–4 mm untuk rangka bivak agar tidak mudah putus.',
    ],
    recommendedProductIds: ['tenda-dome-2-3p', 'kompor-windproof-nesting'],
    stepVisualIds: [
      'lash-square',
      'lash-square',
      'knot-hitch',
      'lash-tripod',
      'knot-hitch',
    ],
    youtubeVideoId: 'FM8WfhNyEcI',
  ),
];

const List<ChecklistCategory> hikingChecklistCategories = [
  ChecklistCategory(
    title: 'Navigasi & Komunikasi',
    icon: Icons.explore_rounded,
    items: [
      'Peta offline terunduh di aplikasi (Zoom 11–15)',
      'Powerbank penuh + kabel charger cadangan',
      'Headlamp / senter + baterai cadangan',
      'Peluit darurat & kompas',
      'Kartu identitas (KTP/SIM) & dokumen SIMAKSI',
    ],
  ),
  ChecklistCategory(
    title: 'Pakaian & Perlindungan Diri',
    icon: Icons.checkroom_rounded,
    items: [
      'Jaket windproof / waterproof (outer layer)',
      'Jaket hangat / fleece (mid layer)',
      'Baju cepat kering (quick-dry, hindari katun)',
      'Jas hujan / ponco',
      'Sepatu gunung ber-grip baik & kaus kaki cadangan',
      'Sarung tangan, kupluk/beanie, & buff',
    ],
  ),
  ChecklistCategory(
    title: 'Shelter & Tidur',
    icon: Icons.nights_stay_rounded,
    items: [
      'Tenda dome tahan angin + pasak lengkap',
      'Sleeping bag sesuai suhu gunung (comfort 0–10°C)',
      'Matras foil / matras angin',
      'Emergency blanket (alumunium foil)',
      'Dry bag / trash bag untuk melapisi isi tas',
    ],
  ),
  ChecklistCategory(
    title: 'Logistik & Masak',
    icon: Icons.local_dining_rounded,
    items: [
      'Air minum minimal 2–3 liter per orang saat start',
      'Kompor portable, nesting, & gas kaleng',
      'Korek api tahan angin / pemantik cadangan',
      'Makanan tinggi energi (oat, cokelat, gula merah, kurma)',
      'Oralit / elektrolit pencegah kram',
    ],
  ),
  ChecklistCategory(
    title: 'P3K & Kebersihan',
    icon: Icons.medical_information_rounded,
    items: [
      'Perban elastis, kasa steril, plester luka',
      'Antiseptik (betadine/alkohol swab)',
      'Obat pribadi, pereda nyeri, obat maag/diare',
      'Kantong sampah pribadi (bawa turun semua sampah)',
      'Tisu basah & tisu kering secukupnya',
    ],
  ),
];

const List<({String title, String detail})> hikingEthicsInfo = [
  (
    title: 'Registrasi Resmi (SIMAKSI / e-Ticketing)',
    detail:
        'Selalu daftar di basecamp resmi atau portal taman nasional (TNBTS, TNGR, TNGGP, dll) sebelum naik dan lapor kembali saat turun.',
  ),
  (
    title: 'Leave No Trace (Bawa Turun Sampah)',
    detail:
        'Bawa turun seluruh sampah plastik, sisa logistik, dan puntung rokok. Jangan memetik bunga edelweiss atau merusak vegetasi.',
  ),
  (
    title: 'Prioritas Jalur & Rombongan',
    detail:
        'Beri jalan pada pendaki yang sedang naik jika Anda turun. Jangan meninggalkan rekan yang kelelahan sendirian di belakang.',
  ),
  (
    title: 'Cek Status Gunung Api (MAGMA ESDM)',
    detail:
        'Untuk gunung api aktif (Semeru, Merapi, Kerinci, Marapi, Dukono, dll), selalu patuhi radius aman PVMBG yang berlaku di basecamp.',
  ),
];

const List<({String quote, String author})> natureQuotes = [
  (
    quote: 'Bukan gunung yang kita taklukkan, melainkan diri kita sendiri.',
    author: 'Edmund Hillary',
  ),
  (
    quote:
        'Jangan tinggalkan apa pun selain jejak kaki, jangan ambil apa pun selain foto, dan jangan bunuh apa pun selain waktu.',
    author: 'Prinsip Leave No Trace',
  ),
  (
    quote:
        'Puncak hanyalah bonus; pulang ke rumah dengan selamat bersama seluruh rombongan adalah tujuan utama.',
    author: 'Etika Keselamatan Gunung',
  ),
  (
    quote:
        'Gunung selalu mengajarkan kerendahan hati: seberapa tinggi puncak yang kau gapai, kau tetap harus belajar turun dengan selamat.',
    author: 'Catatan Pendaki Nusantara',
  ),
  (
    quote:
        'Di antara sunyinya hutan dan dinginnya kabut puncak, kita belajar bersyukur atas hal-hal sederhana.',
    author: 'Jejak Rimba Indonesia',
  ),
  (
    quote:
        'Setiap langkah kecil di tanjakan terjal adalah bukti bahwa sabar selalu lebih kuat daripada lelah.',
    author: 'Komunitas Pendaki ID',
  ),
];
