# Naskah demonstrasi PixelForge

**Durasi sasaran 13 menit 30 detik.** Siapkan potongan rekaman dari revisi yang sama. Perbesar terminal hingga terbaca, sembunyikan kredensial, tampilkan waktu UTC dan sebutkan bila waktu tunggu dipercepat. Lengkapi angka dari bukti sebenarnya sebelum merekam. Jika bukti belum tersedia, jelaskan kendalanya dan jangan menyatakan tahap tersebut berhasil.

## 00.00–01.00 | Arsitektur

**Layar** • Halaman utama, editor, kemudian diagram laporan. Perlihatkan satu suntingan gambar lokal.

“Selamat malam, Pak. Kami akan menunjukkan bagaimana PixelForge mempertahankan data dan melayani pengguna saat komponen sistem berubah. Gambar yang saya sunting ini diproses di peramban. Ketika aplikasi memeriksa kuota fitur AI, permintaan melewati Nginx dan FastAPI menuju PostgreSQL. Pengujian kami memakai jalur pencatatan kuota tanpa mengirim gambar kepada penyedia AI. Dengan demikian, kami bisa mengulangi pengujian tanpa biaya inferensi.”

## 01.00–02.00 | Tiga layanan Compose

**Layar** • Tampilkan bagian layanan, variabel dan volume dalam compose.yaml. Buka compose.log, status kontainer, lalu respons API.

“Layanan basis data menggunakan volume bernama. Setelah PostgreSQL dapat menerima koneksi, FastAPI menyiapkan tabel dan memeriksa apakah tabel tersebut dapat diakses. Nginx kemudian menyajikan antarmuka dan meneruskan permintaan dengan awalan API. Perhatikan perbedaan antara proses yang hidup dan aplikasi yang benar-benar dapat membaca data. Keduanya kami uji secara terpisah.”

## 02.00–03.20 | Penyimpanan dan pemulihan

**Layar** • Sorot kunci pengujian, jumlah pemakaian, dua ID kontainer dan nama volume. Tunjukkan perintah pencadangan serta hasil pembandingan.

“Kami mencatat satu pemakaian melalui fungsi yang dipakai aplikasi. Sekarang bandingkan identitas kontainer sebelum dan setelah dibuat ulang. Kontainernya harus berganti, sedangkan volume dan data harus tetap sama. Ada risiko lain jika volume ikut hilang. Karena itu, kami juga membuat arsip dengan pg_dump, memulihkannya ke basis data terpisah, kemudian membandingkan seluruh baris yang sudah diurutkan. Selisih sekecil apa pun menggagalkan pengujian.”

## 03.20–04.40 | Kubernetes

**Layar** • Perlihatkan Deployment, Service, ConfigMap, referensi Secret dan probe. Cocokkan PVC, PV, UID Pod basis data dan rekaman peramban.

“Kubernetes menjalankan beberapa salinan antarmuka. FastAPI tetap menggunakan satu proses karena daftar pekerjaan aktif, pembatas permintaan, dan tugas pembersihan berada di memori proses. Menambah salinan API dapat menggandakan batas pekerjaan. Untuk PostgreSQL, StatefulSet memakai klaim yang sama saat Pod dibuat ulang. Perhatikan identitas Pod dan volume pada kedua waktu pengamatan. Saat penggantian, amati replacement.json. Proses dapat tetap hidup walaupun Service kehilangan tujuan yang siap. Sebutkan jumlah respons 502 dan 503 serta waktu pemulihan yang tercatat. Setelah pulih, sisa kuota harus tetap dua.”

## 04.40–05.45 | Pemulihan otomatis

**Layar** • Tampilkan before.txt, perintah penghapusan, peristiwa pengendali, after.txt dan bagian http.log pada rentang yang sama.

“Di sini kami sengaja menghapus satu Pod antarmuka. Pengendali mencoba memenuhi kembali jumlah Pod yang diinginkan. Kami membandingkan UID agar dapat membedakan Pod baru dari Pod yang bertahan. Keberadaan Pod baru saja belum cukup. Pod tersebut harus siap menerima permintaan. Sambil menunggu, kami memeriksa halaman utama melalui Service dan menghitung respons yang gagal.”

## 05.45–07.35 | Peningkatan dan penurunan beban

**Layar** • Bandingkan hpa.log, scaling.txt, load.log dan panel CPU. Tunjukkan kondisi awal, pelampauan ambang, penambahan Pod, penghentian lalu lintas, dan penurunan jumlah Pod. Baca nilai aktual beserta waktunya.

“Pengendali menggunakan permintaan CPU sebesar 50 milicore untuk kontainer Nginx. Target 60 persen berarti sekitar 30 milicore per salinan. Kami memulai pengamatan saat dua Pod siap. Klien kemudian meminta berkas manifes aplikasi selama tiga menit. Angka ini mengukur penyajian berkas statis. Bandingkan dengan 12 sesi editor di traffic.json serta latensi API dan pembacaan basis data di api-load.json. Bandingkan tingkat pemakaian CPU dengan target, lalu ikuti perubahan jumlah Pod yang diminta dan jumlah yang sudah siap.”

“Setelah beban dihentikan, jumlah Pod dapat tetap tinggi untuk beberapa saat. Jendela stabilisasi selama 90 detik mengurangi perubahan akibat fluktuasi sesaat. Periksa kapan pemakaian turun dan kapan jumlah Pod kembali ke dua. Kami tidak mengubah jumlah replika secara manual. Jika pengendali tidak mengambil tindakan, hasil tersebut harus dilaporkan.”

## 07.35–08.40 | Pembaruan dan pengembalian versi

**Layar** • Sorot dua referensi image, identitas image yang berjalan, status peluncuran, perintah undo, lalu hasil permintaan selama transisi.

“Kami memulai dengan revisi sebelumnya dan memasang kandidat baru. Lihat forward.json dan undo.json. Nama berkas JavaScript dan CSS bergantung pada versi. Kami menyiapkan kedua versi aset di setiap Pod sebelum mengubah halaman utama. Sesi yang dibuka sebelumnya tetap harus bisa memuat editor, mengubah kecerahan, dan mengunduh gambar. Pod sebelumnya baru dilepas setelah penggantinya siap. Kami kemudian mengembalikan versi sebelumnya dan mencocokkan identitas image, sebelum memasang kembali kandidat. Pengembalian ini hanya menyentuh antarmuka. Perubahan skema basis data memerlukan prosedur tersendiri.”

## 08.40–09.50 | Diagnosis gangguan

**Layar** • Perlihatkan hasil akses Service probe, label Pod dan EndpointSlice di fault.log. Perlihatkan hasil setelah koreksi.

“Kami membuat salinan Service khusus untuk percobaan. Service ini memilih label probe, sedangkan Pod sasaran memiliki label backend. Jika tidak ada alamat tujuan, proses yang sehat pun tidak dapat dijangkau melalui Service tersebut. Kami memeriksa label, memperbaiki pemilih, lalu meminta ulang halaman status. Bandingkan daftar alamat dan respons HTTP sesudah koreksi. Pengujian ini tidak mengubah Service yang melayani pengguna.”

## 09.50–11.00 | CI/CD

**Layar** • Buka pemeriksaan Quality, hasil pemindaian, ringkasan penerbitan jika tersedia, serta references.txt. Tunjukkan SHA dan tautan eksekusi.

“Lint, pengujian, pemeriksaan tipe, serta anggaran Lighthouse menjaga perilaku aplikasi. Setelah pemindaian, kami menyimpan dan memuat ulang kedua citra serta membandingkan identitasnya. Citra pada pull request dimuat secara lokal ke klaster sementara. Jalur penerbitan hanya tersedia dari cabang utama tepercaya. Untuk membuktikan pengiriman melalui registri, kita harus mencocokkan digest dari GHCR dengan referensi pada penerapan yang berhasil. Tanpa kedua bukti tersebut, tahap penerbitan masih terbuka.”

## 11.00–12.50 | Prometheus dan Grafana

**Layar** • Tampilkan Targets, hasil kueri, lalu tangkapan dasbor sebelum, selama, dan setelah beban. Tunjukkan satu nilai beserta satuannya pada setiap panel utama.

“Prometheus mengumpulkan status Pod, pemakaian sumber daya, dan jumlah permintaan HTTP dari sumber yang berbeda. Grafana mengakses data itu melalui sumber data yang telah dikonfigurasi. Kita mulai dari status kesiapan, kemudian memeriksa CPU dan memori. Panel CPU menjumlahkan penggunaan seluruh kontainer dalam satu Pod. HPA hanya mempertimbangkan kontainer Nginx.”

“Sekarang bandingkan laju permintaan dengan jumlah replika. Permintaan pemeriksaan kesehatan juga ikut dihitung sehingga nilai awal dapat lebih besar dari nol. Untuk mengetahui keberhasilan permintaan, kita harus membaca catatan klien. Bandingkan persentil ke-95 waktu respons API dengan latensi dari klien. Panel kesalahan API tidak menghitung respons 502 yang dibuat oleh Nginx. Perhatikan juga status pengumpulan metrik. Hilangnya data saat gangguan tidak berarti layanan sehat.”

## 12.50–13.30 | Kesimpulan

**Layar** • Buka matriks bukti, sebutkan keterbatasan dan kontribusi nyata masing-masing anggota.

“Kesimpulan kami mengikuti hasil pengujian pada revisi yang ditampilkan. Kami membedakan bukti penyimpanan data, pemulihan layanan, dan penyesuaian kapasitas karena ketiganya menguji risiko yang berbeda. Penggunaan satu API dan satu basis data masih membatasi ketersediaan sistem. Sebelum penerapan jangka panjang, kami perlu menguji pemulihan cadangan di lingkungan tujuan dan memastikan pengamanan akses. Terima kasih.”

## Pemeriksaan sebelum pengumpulan

Setiap anggota kelompok yang berjumlah tiga atau empat orang menjelaskan kontribusinya dan menunjukkan bukti yang dipahaminya. Pastikan suara jelas, rekaman terbaca dan durasi akhir 12–15 menit. Unggah video, uji tautan publik dari jendela privat, cantumkan tautan dalam laporan, lalu kumpulkan PDF, kode, konfigurasi dan bukti melalui Channel UAS di Microsoft Teams.
