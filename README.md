# Ball Sort Party

Flutter + Flame ile yazılmış, offline çalışan bir spor topu sıralama bulmacası (iOS & Android, dikey ekran).

## Çalıştırma

```bash
flutter pub get
open -a Simulator            # iPhone simülatörünü açar
flutter run                  # veya: flutter run -d "iPhone 17 Pro"
```

## Test & analiz

```bash
flutter analyze
flutter test
```

## Yapı

```
lib/
  game/engine/     Saf Dart kurallar motoru (GameState, GameEngine, Solver) – animasyondan bağımsız
  game/levels/     200 seviye (level_data.dart), zorluk bantları, Level modeli, difficulty.dart
  game/render/     Prosedürel 2.5D top çizimi (görsel dosya yok)
  game/flame/      Flame tahtası: şişeler, toplar, animasyonlar, parçacıklar
  data/            PlayerProgress (kayıt), EconomyConfig (tüm fiyat/ödüller), GiftConfig (hediye olasılıkları)
  audio/           AudioService (müzik + efekt kanalları, kısma, arka plan) + audioplayers backend
  services/        Banner + ödüllü reklam servisleri (yerel limitli ödüller)
  core/            Tema, renkler, butonlar, diyaloglar, konfeti
  screens/         Ana menü, oyun, seviyeler, mağaza, koleksiyon, ayarlar, can bitti
tool/level_tool.dart   Seviye üretici + BFS ile optimum hamle (par) hesaplayıcı
tool/gen_audio.dart    Tüm müzik ve efektleri sıfırdan sentezler (assets/audio/CREDITS.md)
tool/level_metrics.dart  Seviye zorluk raporu (par, durum sayısı, çıkmaz %, sıradan oyuncu başarı %)
tool/level_search.dart   Zorluk hedefine uyan dizilim arar
tool/level_gen.dart      200 seviyeyi gruplar halinde üretir (kanıtlanmış çözülebilirlik, tekrar/benzerlik filtresi)
lib/economy/           EconomyService: yerel ↔ sunucu ekonomisi, çevrimdışı kuyruk
functions/             Cloud Functions (TypeScript): sunucu otoriteli ekonomi
```

## Seviyeler

200 seviye, 8 zorluk bandı: Başlangıç (1–5), Kolay (6–10), Orta (11–20), Orta-Zor (21–35), Zor (36–50), Uzman (51–100), Usta (101–150), Efsane (151–200).

51–200 arasında her onlu grubun altıncı bölümünde hedef kısalır. Grup en uzun çözümle biter.
Başlangıç dizilimleri bu bölümlerde sabittir. İlk 50 bölümün ödülleri korunur, sonrasında ilk
tamamlamada 50 altın verilir. Yayından önce güncel Firestore kurallarını emülatörde
sınayın ve dağıtın. 200. bölüm bitince açılan bölüm sayacı 201 olur.

Her seviye çözücüyle kanıtlanmış çözülebilir (durum sınırına takılmadan), `par` gerçek en kısa çözümdür.
Zorluk, simüle edilmiş "sıradan oyuncu" başarı oranı (bir tahmin, gerçek oyuncu verisi değil),
en kısa çözüm uzunluğu ve çıkmaz durum yoğunluğu ile ayarlandı: `dart run tool/level_metrics.dart`.

## Oyun kuralları (özet)

- Geçersiz hamle: hiçbir şey kaybettirmez; sallanma + hafif ses/titreşim.
- Hamle kalmadı (kesin çıkmaz) veya çözücü "çözüm yok" kanıtladıysa kurtarma ekranı açılır.
  Çözücü bütçesini aşarsa (bilinmiyor) ekran açılmaz. Ekranı açmak can düşürmez.
- Can yalnızca başarısızlık sonrası "Tekrar Dene" ile 1 azalır. Manuel yeniden başlatma ve
  menüye dönüş ücretsizdir. Can: en fazla 5, 20 dakikada 1 yenilenir.
- Ekstra şişe bölüm başına 1 kez (güçlendirici, 200 altınla kurtarma veya reklam ödülü — hangisi önce).
- Sürpriz hediye: 48 saatte bir 1 kutu; olasılıklar ekranda (ⓘ) gösterilir.

## Kayıt

Tüm ilerleme tek bir JSON belgesi olarak tek anahtarda (`player_progress`, şema 2) tutulur;
her yazma belgeyi bütün olarak değiştirir. Çok adımlı işlemler (ör. altınla kurtarma:
altın + şişe + tahta) `PlayerProgress.transaction` ile tek yazmada kaydedilir; satın almalar
istek kimliğiyle idempotenttir. Eski `player_progress_v1` kaydı otomatik taşınır ve yedek olarak korunur.

## Müzik döngüsü (iOS)

audioplayers iOS'ta döngüyü "bitti → başa sar → çal" ile yaptığı için döngü noktasında boşluk oluşur.
iOS'ta müzik `ios/Runner/AppDelegate.swift` içindeki küçük `GaplessMusicPlugin` (AVAudioPlayer,
`numberOfLoops = -1`) ile çalınır; başarısız olursa audioplayers'a düşer. Android: MediaPlayer yerel döngü.

## Bulut kayıt (Firebase)

`ball-sort-party-dev` projesine bağlı: anonim giriş, ilerleme ve yıldızlar Firestore'a
eşitlenir (altın/can yerelde kalır). Oyun çevrimdışı öncelikli çalışır. Mimari, şema, birleştirme kuralları, güvenlik kuralları ve
kurulum adımları: [docs/cloud/README.md](docs/cloud/README.md).

## Güvenlik notu

Sunucu otoriteli ekonomi (`functions/`) yazıldı ve emülatörde test edildi, ancak henüz deploy
edilmedi; o zamana kadar ekonomi cihazda tutulur (cihaz saati can/hediye sayaçlarını etkileyebilir).
Ayrıntılar ve risk değerlendirmesi: [docs/cloud/README.md](docs/cloud/README.md).

## Henüz aktif olmayanlar ("YAKINDA" etiketli)

Gerçek parayla altın paketleri, reklamsız sürüm, satın alımları geri yükleme, gizlilik politikası,
özel top desenleri, 11+ bölümler. Ödüllü reklamlar Google test kimlikleriyle geliştirme ortamında
ve gerçek kimlikler açıkça sağlandığında üretimde çalışır; ekonomi ödülleri cihazda tutulur.
