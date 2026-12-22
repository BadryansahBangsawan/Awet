# Tes Awet di Mac beneran

## Kartu darurat (foto dulu pakai HP)

> **Kalau ada yang aneh, urut dari atas:**
> 1. **Baterai naik terus lewat batas?** Cabut charger. Itu selalu menghentikan pengisian.
> 2. **Buka Terminal**, tempel baris ini, Enter, ketik password Mac (hurufnya memang nggak kelihatan), Enter:
>    `sudo ~/awet-test/awet-helper --restore`
> 3. Muncul **"Charging is back to normal"**: aman, pengisian udah normal. Colok charger lagi. Jangan restart dulu, karena setelah restart Awet ngatur lagi.
> 4. Muncul **"NOT restored"**: jalankan sekali lagi. Masih sama? Matikan Mac, tunggu 30 detik, nyalakan, login, lalu ulangi nomor 2.
> 5. **Layar hitam atau macet?** Tahan tombol power 10 detik sampai mati. Tunggu 30 detik, colok charger, nyalakan, **login**, lalu nomor 2. Yang belum disimpan bakal hilang, makanya simpan semua sebelum mulai.
> 6. **Charger nyolok tapi baterai malah turun?** Langsung nomor 2. Restart aja nggak cukup.
>
> SSD nggak dibutuhkan untuk semua ini, dan aplikasi Awet juga nggak.

Kartu ini baru bisa dipakai **setelah langkah 0**, karena programnya disalin di situ. Sebelum itu Awet belum ngatur apa-apa.

## Aturan main

- **Kamu**: colok, cabut, tutup layar, klik di Awet, dan tempel semua baris yang diawali `sudo`. Agent nggak bisa ngetik password. Password bakal ditanya lagi tiap beberapa menit, itu normal.
- **Agent**: jalanin perintah lain, baca log, bilang lanjut atau berhenti.
- Urut dari atas. Kena tanda **Berhenti**? Pakai kartu nomor 2, catat yang terjadi, jangan lanjut.
- Waktunya sekitar 5 jam di dekat Mac (langkah 5 paling lama, banyak nunggunya), habis itu 72 jam dipakai biasa.
- Yang dibandingkan sama batas itu `level` di log. Angka di menu bar macOS boleh beda 1 sampai 4.

**Dua hal yang perlu kamu tahu**
- **FileVault**: di layar login sesudah nyala, Awet belum jalan dan belum ada yang jaga batas. Jadi begitu Mac nyala, langsung login.
- **Mode baterai aja** (keran colokan ditutup) tetap nyala walau Mac di-restart. Baru berhenti sendiri di 15%. Cara keluarnya: buka lagi kerannya, atau kartu nomor 2.

## Sebelum mulai (kamu)

1. Simpan semua kerjaan, tutup semua aplikasi, build, dan agent lain.
2. Baterai di **55 sampai 65%**, charger ada di dekat kamu.
3. Keluar dari BatFi, dan matiin "buka saat login"-nya. Batas pengisian di Setelan Mac > Baterai juga mati.

## 0. Siapin

Agent, di folder repo:

```
git status --short                    # harus kosong
ls ~/Library/Keychains/awet-signing.keychain-db || scripts/make-certificate.sh
AWET_SIGN_ID="Awet Signing" scripts/build-app.sh release
codesign -dvv build/Awet.app/Contents/Library/LaunchServices/awet-helper 2>&1 | grep -E 'Identifier|Authority|Signature'
mkdir -p ~/awet-test
ditto build/Awet.app /Applications/Awet.app
cp /Applications/Awet.app/Contents/Library/LaunchServices/awet-helper ~/awet-test/awet-helper
cp <path file ini> ~/awet-test/hardware-test.md
~/awet-test/awet-helper --restore     # tanpa sudo: harus cuma muncul cara pakai
ps -axo pid,comm | grep -E 'BatFi|AlDente|/batt$'
```

- Sertifikat dibuat sekali seumur hidup Awet. Belum ada di Mac ini. Simpan cadangan yang disebut skripnya.
- `codesign` harus nyebut `com.awet.helper` dan `Authority`.
- Baris terakhir harus kosong. `BatFiHelper` masih ada semenit setelah BatFi ditutup? Restart Mac, terus cek lagi.

Habis itu **kamu**: foto kartu di atas, **eject SSD**, buka Terminal, dan tempel baris nomor 2 dari kartu **tanpa Enter**. Biarin jendelanya kebuka. Agent mulai lagi dari `~/awet-test`.

**Berhenti** kalau `Signature=adhoc`, atau BatFi masih jalan setelah restart.

## 1. Baca dulu, belum ngatur

Agent, di jendela sendiri, dibiarin jalan:

```
~/awet-test/awet-helper --log ~/awet-test/run.csv 1
```

Benar kalau: satu baris per detik, `level` masuk akal, `stop_key` = `allow`, `adapter_key` = `in`, dan `ma` positif waktu ngecas.

**Berhenti** kalau `stop_key` bukan `allow` atau `adapter_key` bukan `in`. Artinya ada program lain yang ngatur.

## 2. Pasang, batas 100

Kamu: di Awet geser batas ke **100**, batas watt mati, aturan kosong. Lalu Setelan > Izin baterai > **Pasang**.

```
sudo launchctl print system/com.awet.helper | grep -E 'state|pid'
~/awet-test/awet-helper --status
ls -l /Library/PrivilegedHelperTools/com.awet.helper
```

Benar kalau: `state = running`, `phase: charging-to-100`, pemilik `root wheel`, izin `-rwxr-xr-x`, dan log tetap `allow` dan `in`.

`stop` bareng `heat-paused` itu istirahat karena panas (40 °C), bukan rusak. Tunggu adem, cek lagi.

**Coba kartunya sekarang**, selagi aman: kamu tekan Enter di jendela tadi. Harus muncul "Charging is back to normal". Lalu pasang lagi di Setelan > Izin baterai (kalau yang muncul "Cabut izin", klik itu dulu, baru "Pasang"). Siapin lagi baris nomor 2 di jendela itu.

**Berhenti** kalau muncul `cut`, `stop` tanpa `heat-paused`, atau kartunya nggak bilang "back to normal".

## 3. Berhenti ngecas pertama kali

Layar kebuka, charger nyolok. Kamu: geser batas ke **2 di atas `level`**, lanjut ngecas di 5 di bawahnya.

Benar kalau:
- `stop_key` jadi `stop` sekitar 0,3 sampai 2 sebelum batas. Yang pertama memang sengaja lebih awal.
- `ma` turun ke 30 atau kurang. **Catat berapa detik** dari `stop` sampai situ.
- `phase` jadi `holding-at-<batas>`. Boleh ngecas sebentar sekali lagi dulu.
- Sepuluh menit kemudian `level` nggak lewat batas + 0,1.

**Berhenti** kalau 60 detik setelah `stop`, `ma` masih di atas 30.

## 4. Mutus charger dari dalam (SSD udah dicabut, kerjaan udah disimpan)

**4a.** Layar kebuka. Kamu: tutup **keran colokan** di Awet satu menit, terus buka lagi.
Benar kalau: dalam 3 detik `adapter_key` = `cut` dan `ma` minus, Mac tetap nyala. Setelah dibuka, 3 detik kemudian `in` lagi. Catat apakah `adapter` tetap `1`.

**4b.** `level` harus **54 atau lebih**, karena batas paling rendah 50. Kurang? Cas dulu. Kamu: geser batas ke 3 di bawah `level`.
Benar kalau: `draining-to-<batas>` dan `cut`, lalu di batas jadi `in`, `stop`, `holding`. Sekitar 10 sampai 20 menit. Di tengahnya tutup layar 20 detik, buka lagi: selama layar ketutup harus `in` (dua detik pertama boleh belum).

Setelah layar dibuka, Awet bisa masih bersikap kayak tidur **sampai semenit**: belum ngecas, charger tersambung. Itu normal.

**Berhenti** kalau 10 detik setelah `cut` `ma` nggak minus, atau 10 detik setelah keran dibuka belum `in`. Pakai kartu nomor 2, terus cabut dan colok charger.

## 5. Tidur

Charger nyolok, batas **10 di atas `level`**, tanpa monitor luar. Setelah layar dibuka tunggu semenit sebelum menilai.

| | Kamu | Benar kalau |
|---|---|---|
| a | Tutup layar 30 menit | `level` naik kurang dari 0,5 |
| b | Batas ke 3 di bawah `level` (`level` minimal 54), tunggu `cut`, tutup layar 10 menit | baris pertama setelah bangun `in`, `level` turun paling banyak 0,5 |
| c | **Balikin batas ke 10 di atas `level`.** Lagi ngecas: cabut, tutup layar, tunggu 5 menit, colok, tunggu 30 menit. **Ulangi 3 kali** | tiap kali `level` naik kurang dari 0,5 |
| d | Lagi ditahan di batas: cabut, tutup layar, tunggu 5 menit, colok, tunggu 30 menit | `level` nggak lewat batas |
| e | Layar Mac kebuka, lagi ngecas. Agent: `pmset displaysleepnow`, tunggu 5 menit | `ma` positif di semua baris |

Di c agent juga lihat jam bangunnya: `pmset -g log | grep -i wake | tail`. Kalau e gagal, catat aja, nggak bahaya.

**Berhenti** kalau `level` lewat batas + 1, atau turun lebih dari 1 di b.

## 6. Program mati, Mac restart, Awet dihapus

| | Kamu | Benar kalau |
|---|---|---|
| a | Lagi ditahan: `sudo pkill -9 -f PrivilegedHelperTools/com.awet.helper` | dalam 15 detik `allow` sebentar, terus `stop` lagi |
| b | Keluar dari Awet, tunggu 5 menit | tetap `stop`. Memang begitu maunya |
| c | Restart Mac, **langsung login**, catat berapa lama di layar login. Agent nyalain log lagi | semenit setelah login `stop` lagi, `level` paling banyak batas + 1 |
| d | Matiin Mac dengan charger nyolok, 10 menit, nyalakan, langsung login | catat `level` sebelum dan sesudah. **Naik itu wajar**, yang dicari berapa banyak |
| e | Keluar dari Awet, buang ke Sampah, tunggu 12 menit | `allow` dan `in` |
| f | Balikin Awet dari Sampah, buka | `stop` balik sendiri |
| g | Setelan > Izin baterai > **Cabut izin** | `allow` dan `in`, dan `ls /Library/PrivilegedHelperTools/com.awet.helper` bilang nggak ada |

Setelah g, pasang lagi buat langkah 8.

**Berhenti** kalau setelah a, c, atau f semenit lewat dan belum `stop` padahal `level` di batas.

**Cabut manual**, kalau tombol "Cabut izin" nggak ada. Hanya setelah kartu nomor 2 bilang "back to normal":

```
sudo rm -f /Library/LaunchDaemons/com.awet.helper.plist /Library/PrivilegedHelperTools/com.awet.helper
sudo rm -rf "/Library/Application Support/Awet"
```

## 7. Tidur waktu baterai hampir habis

Cuma kalau baterai memang lagi di bawah 15%. Jangan dikuras sengaja. Batas 80, colok, langsung tutup layar satu jam.

Benar kalau: `pmset -g log | grep -i rtc | tail` nunjukin Mac bangun 2 sampai 15 menit setelah ditutup, dan `level` sekitar 20 sampai 30.

Dilewat? Tulis di hasil: **"bangun terjadwal belum dites"**. Ini satu-satunya tesnya.

**Berhenti** kalau setelah bangun `level` di atas 80.

## 8. Pakai biasa 72 jam

Batas 80, lanjut di 70, BatFi tetap mati. SSD boleh dicolok lagi. Agent:

```
~/awet-test/awet-helper --log ~/awet-test/long.csv 5
```

Cek sekali sehari dan di akhir:

```
awk -F, 'NR>1 && $4 != "" && $4 > m {m=$4; t=$1} END {print "paling tinggi", m, "jam", t}' ~/awet-test/long.csv
awk -F, 'NR>1 && $15 == "cut" && $13 == 1' ~/awet-test/long.csv | head
```

Benar kalau: paling tinggi 80,5 (kecuali kamu minta penuh, atau Mac baru dimatiin sambil nyolok), dan perintah kedua cuma ngasih satu dua baris di sekitar layar ditutup.

**Berhenti** kalau `level` lewat 81 padahal Mac nggak habis dimatiin dan kamu nggak minta penuh.

## Selesai

- Lanjut pakai Awet: biarin terpasang, BatFi tetap mati.
- Nggak jadi: Setelan > Izin baterai > Cabut izin, pastiin log `allow` dan `in`, baru nyalain BatFi.
- Agent kirim: dua file CSV, detik dari langkah 3, `adapter` dari 4a, hasil 5c (tiga kali) dan 5e, lama di layar login 6c, kenaikan 6d, dan langkah 7 dites atau nggak.
