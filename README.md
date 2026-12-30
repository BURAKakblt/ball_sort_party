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
  game/levels/     Bölüm kataloğu (level_catalog.dart), paketler (packs/), zorluk bantları, Level modeli, difficulty.dart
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

Bölümler 50'lik **paketler** halinde yayınlanır (`lib/game/levels/packs/`); şu an 200 bölüm,
8 zorluk bandı: Başlangıç (1–5), Kolay (6–10), Orta (11–20), Orta-Zor (21–35), Zor (36–50),
Uzman (51–100), Usta (101–150), Efsane (151–200). 200 kalıcı bir sınır değildir.

- **Tek kaynak:** `LevelCatalog` (`kLevelPacks`). Bölüm sayısına bağlı her şey (ilerleme, kilitler,
  seviye listesi, sunucu kopyası, Firestore kuralları) buradan okunur.
- **Yeni paket eklemek:** `packs/` altına sonraki aralığı (ör. `pack_0201_0250.dart`) ekleyin,
  `kLevelPacks` sonuna bağlayın, `dart run tool/export_levels.dart` çalıştırın (levels.json,
  çözüm fikstürü ve `firestore.rules` içindeki ÜRETİLMİŞ blok yenilenir). Bölüm numaraları kalıcı
  kimliktir: asla yeniden numaralanmaz, araya bölüm eklenmez.
- **Yayın sırası:** yeni kurallar (ve kullanılıyorsa functions) uygulama güncellemesinden ÖNCE
  deploy edilir. Kurallar yalnızca yayınlanmış bölümlere ve `maxLevel() + 1` açılma işaretine
  izin verir.
- **İlerleme:** son bölümü bitiren oyuncunun açılma işareti `son + 1` olarak saklanır; yeni paket
  gelince o bölüm otomatik açılır. Bu arada "Yeni bölümler çok yakında!" gösterilir ve tüm
  bölümler tekrar oynanabilir. İlk tamamlama ödülü bölüm başına bir kezdir; ilk 50 bölümde
  20→50 artar, sonrasında her yeni bölümde 50 altındır.
- **Eski sürümler:** bulut eşitlemesi, uygulamanın henüz bilmediği bölümlerin kayıtlarını olduğu
  gibi geri yazar; eski bir cihaz yeni bölümlerdeki ilerlemeyi silemez (kurallar da gerilemeyi
  reddeder).
- **Mekanikler (motor hazır, henüz hiçbir bölümde kullanılmıyor):** gizemli top (`H`), kilitli
  şişe (`L`, bir top türü tamamlanınca açılır) ve buzlu şişe (`I`, belirli sayıda başarılı
  transferden sonra çözülür) `lib/game/engine/mechanics.dart` içinde. Yeni bir şişe mekaniği,
  `BottleModifier` alt sınıfı ve `verify.ts` karşılığıyla eklenir; motor, çözücü ve karıştırma
  yalnızca bu arayüzü kullanır. Bölüm başına en fazla 9 şişe (+1 ekstra) ve 7 top türü.
- **Toplar:** 9 spor topu (1.0'ın beşi + bowling `W`, golf `G`, bilardo `P`, Amerikan futbolu
  `A`). Kodlar kalıcıdır. Yeni dört top henüz hiçbir bölümde kullanılmıyor.
- **Ön izleme (yalnızca geliştirici):** toplar, mekanik animasyonları, sesler ve öğretici kartlar
  gerçek oynanabilir tahtalarda. Bellek içi kayıt kullanır; Firebase, reklam ve gerçek ilerlemeye
  dokunmaz; release derlemesinde açılmaz.
  - Simülatör: `flutter run -t lib/main_preview.dart` ya da ayrı uygulama olarak
    `SIM_UDID=<udid> tool/build_ios_preview.sh`.
  - Gerçek iPhone: yalnızca `IOS_DEVICE_ID=<id> tool/build_ios_preview.sh --device`. Bu derleme
    ayrı bundle ID (`com.ballsortparty.ballSortParty.preview`, adı "BSP Ön İzleme") kullanır;
    TestFlight uygulamasının yerine geçmez, onun kayıtlarına erişemez. Gerçek cihazda
    `flutter run -t lib/main_preview.dart` kullanma: üretim bundle ID'siyle kurulur ve TestFlight
    uygulamasının yerini alır.
  - Açılış durumu: `--dart-define=PREVIEW_PAGE=1 --dart-define=PREVIEW_BOARD=3
    --dart-define=PREVIEW_AUTOPLAY=true --dart-define=PREVIEW_STEPS=2` (aynı adlar simülatörde
    yeniden derlemeden `SIMCTL_CHILD_PREVIEW_PAGE=1 xcrun simctl launch ...` ile de verilebilir).
  - Görsel inceleme: `flutter test tool/visual_review/capture_test.dart` ve
    `tool/visual_review/closeups_test.dart` → `artifacts/visual-review/`. Bu klasör git dışındadır;
    ekran görüntüleri ve kayıtlar depoya eklenmez.
- **Ritim:** her 10. bölüm grup finali, her 50. bölüm kilometre taşı, grubun 6. bölümü nefes
  aldıran bölümdür (`LevelRhythm`). Zorluk doğrusal ve sonsuz artmaz.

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
