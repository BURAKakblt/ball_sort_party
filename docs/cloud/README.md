# Ball Sort Party — Bulut kayıt (Aşama 1)

Durum: **`ball-sort-party-dev` projesine bağlı** (Android `com.ballsortparty.ball_sort_party`,
iOS `com.ballsortparty.ballSortParty`). Anonim giriş ve ilerleme eşitlemesi gerçek projede
çalışıyor; `firestore.rules` dev projesine deploy edildi (2026-11-29).
Hiçbir yerde sahte "eşitlendi" gösterilmez.

## Mimari

```
PlayerProgress (yerel, tek gerçek kaynak, offline-first)
   │  exportCloudProgress / applyCloudProgress (yalnızca ileri)
SyncService ── SyncOutbox (bekleyen değişiklik + yeniden deneme, kalıcı)
   │
   ├─ AuthService        → FirebaseAuthService (anonim + hesap bağlama)
   ├─ CloudRepository    → FirestoreCloudRepository (transaction ile birleştir+yaz)
EconomyService ── EconomyBackend → FunctionsEconomyBackend (callable, sunucu otoritesi)
cloud_bootstrap.dart: Firebase init, App Check, emülatörler; hata → "yapılandırılmadı"
```

| Dosya | Görev |
|---|---|
| `lib/cloud/cloud_models.dart` | `CloudProgress`, `CloudLevelRecord` (ekonomi alanı YOK) |
| `lib/cloud/progress_merge.dart` | Cihazlar arası birleştirme kuralları |
| `lib/cloud/sync_outbox.dart` | Çevrimdışı bekleyen değişiklikler, üstel geri çekilme |
| `lib/cloud/sync_service.dart` | Eşitleme durumu ve akışı |
| `lib/cloud/cloud_backend.dart` | Arayüzler (Auth, Repository) ve hata türleri |
| `lib/cloud/firebase_backend.dart` | Firebase Auth / Firestore uygulamaları |
| `lib/economy/` | Sunucu ekonomisi istemcisi (Aşama 2) |
| `functions/` | Cloud Functions (Aşama 2, deploy edilmedi) |
| `lib/cloud/cloud_config.dart` | Mod (auto/emulator/off), App Check debug ↔ production |
| `lib/cloud/cloud_bootstrap.dart` | Başlatma; asla oyunu engellemez |
| `lib/firebase_options.dart` | `flutterfire configure` çıktısı (yalnızca herkese açık kimlikler) |
| `firestore.rules`, `firebase.json`, `test-rules/` | Kurallar, emülatör, kural testleri |

## DEV / PROD ayrımı

- `ball-sort-party-dev` kimlikleri yalnızca debug/DEV akışında kullanılır. Release
  temel yapılandırması (`ios/Flutter/Release.xcconfig`) teknik beta için
  `FIREBASE_ENV=dev`, `ADS_DISABLED=1` ve çevrimdışı davranışla gelir; release
  derlemesi bu ayarlarla DEV Firebase'e bağlanmaz.
- `FIREBASE_ENV=prod` seçildiğinde `FIREBASE_PROD_*` dart-define değerlerinin
  tamamı olmadan uygulama **DEV seçeneklerine düşmez**; bulut katmanı
  `not configured` durumunda kalır.
- Oluşturulan PROD projesi `ball-sort-party-prod` olarak `.firebaserc`
  içindeki `prod` alias'ına eklenmiştir; `default` alias hâlâ
  `ball-sort-party-dev`'dir.
- iOS üretim arşivi için `ios/Flutter/Prod.xcconfig.example` dosyası
  `Prod.xcconfig` olarak kopyalanmalı, Firebase Console kimlikleri ve içindeki
  gerçek AdMob App/unit ID'leri korunmalıdır. Aynı arşivde
  `APP_ENV=prod`, `ADS_DISABLED=0` ve dört AdMob unit dart-define'i verilmeden
  Flutter reklam yapılandırması üretime geçmez. `Prod.xcconfig` Git'e alınmaz;
  Xcode doğrulama adımı eksik/yer tutucu değerlerde arşivi durdurur.
- Android'de üretim işareti `BSP_BUILD_ENV=production`,
  `FIREBASE_PROD_CONFIGURED=1` ve gerçek `FIREBASE_PROD_PROJECT_ID` ile
  verilmeden build engellenir. Örnek: `android/production.properties.example`.
- PROD Firebase projesi oluşturulmuştur. Downloads'taki
  `GoogleService-Info.plist` dosyası `PROJECT_ID=ball-sort-party-prod` ve
  `BUNDLE_ID=com.ballsortparty.ballSortParty` olarak doğrulanmıştır. Dosya ve
  API anahtarı repoya eklenmemiştir; üretim derlemesinde yerel/CI secret olarak
  sağlanmalıdır.
- Yerel dosyayı tekrar doğrulamak için `tool/validate_firebase_prod_plist.sh`
  çalıştırılabilir; bu araç yalnızca beklenen proje ve bundle kimliklerini
  kontrol eder, plist'i repoya kopyalamaz.

İOS/Android üretim derlemesinde Flutter tarafı için aynı kimlikler
`--dart-define=FIREBASE_ENV=prod` ve `--dart-define=FIREBASE_PROD_*` ile tekrar
verilmelidir. Eksik, tutarsız veya yer tutucu değerler çevrimdışı kalır; canlı
mağaza derlemesi için Xcode/Gradle doğrulaması da başarısız olur.

## Firestore şeması

```
users/{uid}                     sunucu oluşturur (istemci: yalnız okur)
users/{uid}/progress/main       istemci yazar (doğrulanır, geriye gidemez)
  schema: 1
  unlockedLevel: int (1..51)
  levels: { "<n>": { stars: 1..3, sig: string, at?: int } }
  runs:   { "<n>": LevelRun JSON (status, layout, history, rev, at, …) }
  updatedAtMs: int, deviceId: string, serverUpdatedAt: serverTimestamp
users/{uid}/economy/state       SUNUCU yazar: coins, lives, nextLifeAt, items…
users/{uid}/purchases/{id}      SUNUCU yazar: mağaza makbuzları/hakları
```

İlerleme tek belgede tutulur: bir eşitleme = bir transaction (oku → birleştir → yaz),
böylece aynı anda eşitleyen iki cihaz birbirinin ilerlemesini silemez.

## Birleştirme kuralları (ilerleme asla geriye gitmez)

- Açık bölüm: en büyüğü. Temizlenmiş bölüm her zaman bir sonrakini açar.
- Yıldız: güncel dizilimde kazanılan kayıt, eski ("legacy") kaydı yener; ikisi de
  aynı türdeyse yüksek yıldız kazanır.
- Kayıtlı deneme: yüksek revizyon kazanır; eşitlikte **FAILED** kazanır (cihaz
  değiştirerek ücretsiz yeniden başlama yok). Başka cihazda bitirilen bölümün eski
  denemesi silinir.
- Değişmeli, birleşmeli, idempotent (300 rastgele senaryoyla test edilir).
- Buluttan gelen veri altın/can/eşya **vermez**; başka cihazda bitirilen bölüm burada
  "temizlendi" sayılır ama ilk tamamlama altını tekrar ödenmez.
- Uygulamanın bilmediği (daha yeni bir içerik paketindeki) bölümlerin `levels`, `runs`,
  `runDeletes` girdileri ve açılma işareti **olduğu gibi** korunur ve geri yazılır
  (`CloudProgress.foreign`). Böylece eski bir sürüm yeni ilerlemeyi silemez.

### 1000+ bölümde belge boyutu

İlerleme tek belgede (`progress/main`) tutulur ve her eşitleme bir transaction ile tüm belgeyi
okuyup yazar. Bölüm kaydı başına yaklaşık 70–110 bayt (`stars`, tam dizilim imzası `sig`, `at`):

| Temizlenen bölüm | Yaklaşık boyut |
|---|---|
| 200 | ~20 KB |
| 1.000 | ~100 KB |
| 5.000 | ~500 KB |
| ~9.000 | 1 MiB belge sınırına yakın |

Firestore ücreti belge başına okunur/yazılır (boyuttan bağımsız), maliyet bölüm sayısıyla artmaz;
yalnızca aktarılan veri büyür. 1.000–2.000 bölüme kadar mevcut şema yeterlidir. Daha ötesi için
iki seçenek: (1) `sig` yerine imzanın kısa özetini saklamak (şema sürümü artışı ve eski kayıtlar
için geçiş gerekir), (2) ilerlemeyi paket başına belgelere bölmek (`progress/p0001` …).
`firestore.rules` içindeki üretilmiş bölüm listesi 1.000 bölümde ~9 KB'tır (kural boyutu sınırı
256 KB).

## Sunucu otoriteli ekonomi (Aşama 2)

Durum: **kod ve emülatör testleri hazır, Cloud Functions deploy EDİLMEDİ** (Blaze planı
gerekir). Fonksiyonlar yokken uygulama yerel ekonomiyle bugünkü gibi çalışır
(`getEconomy` → `not-found` → yerel mod, sessizce).

```
functions/src/economy.json   Fiyat/ödül/hediye tablosu — Dart ile aynı (test/economy/… doğrular)
functions/src/economy.ts     Saf kurallar: fiyat, ödül, can yenilenmesi, hediye, migration, hız sınırları
functions/src/verify.ts      Çözüm kaydını sunucuda yeniden oynatma (levels.json üzerinden)
functions/src/levels.json    Seviye verisi — tool/export_levels.dart üretir
functions/src/index.ts       Callable uçlar (europe-west1), Auth + App Check + transaction + idempotency + ledger
lib/economy/                 EconomyService (UI'nın tek giriş noktası), backend, cüzdan modeli
```

| Uç | İş |
|---|---|
| `getEconomy({legacy?})` | Cüzdanı döndürür; ilk çağrıda oluşturur (tek seferlik, sınırlı migration) |
| `purchaseWithCoins({requestId, item})` | oneLife, lifeRefill, extraBottle, shuffle, undoPack |
| `rescueWithCoins({requestId, level})` | 200 altınla kurtarma (istek kimliği = başarısızlık kimliği) |
| `claimDailyReward({requestId, tzOffsetMinutes})` | Günde bir; iki talep arası en az 20 saat |
| `openGift({requestId})` | 48 saat sunucu saati; ödül sunucuda `crypto.randomInt` ile seçilir |
| `syncEconomyOps({ops})` | Çevrimdışı kuyruk: eşya/can kullanımı, çözüm kaydıyla ilk tamamlama ödülleri |

### Ödüllü reklam / AdMob SSV

İlk ücretsiz mağaza sürümünde ödüllü reklam ekonomisi cihaz üzerindedir:
`GoogleRewardedAdService`, yalnızca Google Mobile Ads SDK'sının
`onUserEarnedReward` callback'i tamamlandıktan sonra `PlayerProgress` içine tek
ödül yazar. +50 altın günde 5, +1 can günde 3 kez; altın reklamları arasında
2 dakika vardır. Sayaçlar ve ödüller yerel kayıtta kalır, çevrimdışı reklam
butonları kapalıdır ve bu akış Cloud Functions/SSV çağırmaz. Firebase yalnızca
ilerleme ve yıldız senkronizasyonu için başlatılır.

Sunucu ekonomisi ve aşağıdaki SSV protokolü ileride kullanılmak üzere korunur;
mevcut uygulama başlangıcı `EconomyService`'i Cloud Functions backend'ine
bağlamaz.

SSV ödülü iki bağımsız sunucu parametresi birlikte `prod` olarak ayarlanmadıkça
kapalıdır: `ECONOMY_ENV=prod` ve `AD_SSV_REWARDS_ENABLED=true`. Böylece DEV
projesinde ikinci parametre yanlışlıkla açılsa bile cüzdan değişmez. İstemci önce
tek kullanımlık oturum alır; Google imzalı callback, oturumdaki ödül türüyle
eşleşmeden ve `transaction_id` tekilleştirilmeden bakiye değiştiremez. İmza
doğrulaması başarısız, oturum süresi geçmiş, tekrar kullanılan veya limit/cap
nedeniyle reddedilen callback'ler ödül üretmez. App Check zorlaması açılmadan
gerçek reklam ödülleri etkinleştirilmemelidir.

Her istek isteğe bağlı `issuedAtMs` taşır (30 günden eskiyse `expired`).

Firestore: `economy/state` (cüzdan), `economyRequests/{id}` (idempotency), `ledger/{id}`
(her bakiye değişikliği + sonuç bakiyesi). Üçü de istemciye kapalı (kurallar + testler).

Kurallar: her işlem tek transaction (cüzdan + istek kaydı okunur → kural → cüzdan + istek
kaydı + ledger yazılır). Aynı `requestId` tekrar gelirse saklanan sonuç döner (çift ödeme /
çift ödül yok; eşzamanlı tekrarlar dahil). Aynı kimlik farklı işlem için kullanılırsa
`already-exists`. Fiyat/miktar istemciden alınmaz; bilinmeyen alanlar `invalid-argument`.
İki cihaz aynı bakiyeyi harcarsa transaction yalnızca bakiyenin izin verdiği kadarını kabul eder.

### Bölüm ödülü: sunucuda çözüm doğrulama

Bölüm ödülü artık ilerleme belgesine değil, **çözüm kaydına** dayanır. Oyun motoru
(`GameEngine`) her denemenin kaydını tutar (`lib/game/engine/solution_proof.dart`):

| Adım | Anlamı |
|---|---|
| `ft` | f şişesinden t şişesine hamle (tek hane) |
| `+` | bir ekstra boş şişe (en fazla 1: güçlendirici / kurtarma) |
| `~L;` | karıştırma sonucu dizilim (şişeler `.` ile) |

**Mekanikler (1.1):** format değişmedi. Gizemli top, kilitli ve buzlu şişe bilgisi kayıttan değil,
bölüm tanımından gelir (`levels.json` → `mechanics`, Dart `LevelMechanics.encode` ile aynı
kodlama: `H0.1,3.0;M2=L:B,4=I:3`). Doğrulayıcı kilitli/buzlu şişeye hamleyi, buzun erken
kullanılmasını, karıştırmayla engelli şişenin değiştirilmesini, gizli topun yerinden oynatılmasını
veya açığa çıkarılmasını reddeder. Dart ↔ TypeScript eşitliği ortak vaka dosyasıyla denetlenir
(`functions/test/mechanics_vectors.json`, `tool/mechanics_vectors.dart` üretir).

Geri alma, geri alınan hamleyi kayıttan siler; kayıt her zaman başlangıçtan mevcut tahtaya
gider. Kayıt yarım kalan denemeyle birlikte saklanır (`LevelRun.proof`); eski kayıtlar
hamle geçmişinden yeniden kurulur ve tahtaya ulaştığı doğrulanır, aksi halde kayıt "yok" sayılır.

Sunucu (`functions/src/verify.ts`) kendi seviye kopyasından (`functions/src/levels.json`)
başlar ve her adımı oyun kurallarıyla uygular; geçersiz hamle, yanlış seviye, bitmemiş tahta,
kuralsız karıştırma (top ekleme/çıkarma, dolu şişeyi değiştirme, doluluk değişimi), ikinci ekstra
şişe reddedilir. Sınırlar: kayıt ≤ 8.192 karakter, ≤ 1.500 hamle, ≤ 10 karıştırma; bir çağrıda
toplam ≤ 64 KB. Ödül bölüm başına bir kez (`rewardedLevels`, kalıcı).

Tek kaynak: seviyeler Dart'ta (`level_data.dart`); `dart run tool/export_levels.dart`
`levels.json` ve çözüm fikstürünü üretir. Dart testi dosyaların güncel olduğunu, ortak
vaka listesi (`functions/test/proof_vectors.json`) iki doğrulayıcının aynı karar verdiğini denetler.

**Önleyemediği:** Sunucu yalnızca "bu hamleler bu bölümü kurallara uygun çözer" diye doğrular,
hamleleri kimin ürettiğini bilemez. Değiştirilmiş bir istemci çözücüyle (repo'da da var)
otomatik çözüm üretip her bölümün ödülünü alabilir: hesap başına en fazla ~1.750 altın, saatte
30 / günde 60 ödül. Karıştırma adımı sunucuda yalnızca "kurallı bir yeniden dağıtım" olarak
doğrulanır (rastgelelik doğrulanamaz): hileli istemci karıştırmayla tahtayı kendi seçtiği kurallı
bir dizilime getirebilir. Bunu ancak App Check (değiştirilmiş istemciyi zorlaştırır), anomali
izleme (ledger) ve gerekirse sunucu tarafından üretilen tohumlu karıştırma azaltır.

### İstek sınırlama

Oyuncu başına, işlem türüne göre sabit pencereler (`RATE_LIMITS`). Sayaçlar cüzdan belgesinde
tutulur: zaten okunan/yazılan belge olduğu için **ek Firestore maliyeti yoktur**. Yalnızca başarılı
işlemler sayılır (reddedilen istek yazma yapmaz); aynı `requestId` ile tekrar, sınırdan önce
yanıtlanır ve cezalandırılmaz. Aşımda `resource-exhausted` + `retryAfterMs`; kuyruktaki işlem
`retry` olarak kalır ve istemci o süre sonra tekrar dener.

| İşlem | Sınır |
|---|---|
| Satın alma + altınla kurtarma | 20/dk, 300/gün |
| Günlük ödül / hediye | 2/gün (doğal sınırlar: günde 1, 48 saatte 1) |
| Bölüm ödülü | 30/saat, 60/gün |
| Çevrimdışı kullanım | 600/saat |

Başarısız isteklerin seli (ör. sürekli yetersiz altın) sayaç yazmaz: bunları `maxInstances`,
App Check ve Auth kayıt kotası sınırlar.

### Hesap kurtarma

- Anonim hesap silinmiş/geçersizse (`user-not-found`, `user-token-expired`) eşitleme bunu fark
  eder, **bir kez** yeni misafir hesap açar ve bu cihazdaki ilerlemeyi yeni hesaba yükler
  (Ayarlar'da açıklama). Devre dışı bırakılan hesap yenilenmez.
- Ekonomi eski hesaba bağlıysa "HESAP DEĞİŞTİ" diyaloğu açılır: eski sunucu bakiyesi taşınamaz.
  Oyuncu onaylarsa yeni hesap sunucudan **sıfır başlangıç cüzdanı** alır; eski hesabın cüzdanı ve
  gönderilmemiş işlemleri cihazda `econ.archived` içinde saklanır (silinmez, aktarılmaz). Yerel
  bakiye yalnızca bir kez, ilk hesaba aktarılabilir. Eski sunucu cüzdanı sunucuda kalır.
- Gelecek (Apple/Google): bağlama `linkWithCredential` ile aynı uid'yi korur, yeni cihazda aynı
  hesapla giriş cüzdanı geri getirir. Bağlamadan kaybolan misafir hesaplar için: sunucu hesap
  oluşturulurken cihaza gizli bir kurtarma anahtarı verir (sunucuda yalnızca özeti); kurtarma
  çağrısı anahtarı + `archived` kaydını sunar, sunucu ledger ile doğrulayıp eski cüzdanı yeni
  hesaba bir kez birleştirir. uid gizli olmadığı için anahtarsız aktarım yapılmaz.

### Migration ve kayıtlar

Anında verilen: altın ≤ 200 + 1.000 + buluttaki bölümlerin ödülleri; eşya ≤ 20; can ≤ 5.
Aşan altının 5.000'e kadarı **emanete** alınır ve her günlük ödülle 100 altın açılır (dürüst uzun
süreli oyuncu kaybetmez, hileli büyük bakiye anında kullanılamaz). Daha fazlası `rejected` olarak
migration raporuna ve ledger'a yazılır; sessizce silinmez. Raporda talep edilen / verilen /
emanet / reddedilen miktarlar ayrı ayrı durur.

Saklama: `economyRequests` ve `ledger` belgelerinde `expireAt` (+90 gün) vardır. TTL politikası
Console'da/CLI'da açılmalıdır (aşağıda). Idempotency TTL'den sonra da korunur: bölüm ödülü,
günlük ödül ve hediye kalıcı cüzdan alanlarıyla (`rewardedLevels`, `dailyDay`, `giftAtMs`)
tekilleşir; satın alma ve kullanım istekleri `issuedAtMs` taşır ve 30 günden eskiyse `expired`
ile reddedilir (kayıt 90 gün yaşar, yani bir tekrar kaydından uzun yaşayamaz). Satın alma
makbuzları / kalıcı haklar (`purchases/*`) `expireAt` almaz ve TTL'e tabi değildir.

```bash
gcloud firestore fields ttls update expireAt --collection-group=economyRequests --enable-ttl --project=ball-sort-party-dev
gcloud firestore fields ttls update expireAt --collection-group=ledger --enable-ttl --project=ball-sort-party-dev
```
(TTL silmeleri Firestore silme işlemi olarak ücretlendirilir.)

### Çevrimdışı davranış (sunucu modu)

- Bölümler oynanır; hamleler, ilerleme ve çözüm kaydı cihazda kaydedilir.
- Eşya ve can **kullanımı** çevrimdışı çalışır, kayıtla aynı yazmada kuyruğa girer; sunucu
  kendi bakiyesi boşsa reddeder ve görünüm sunucuya döner.
- İlk tamamlama ödülü çözüm kaydıyla kuyruğa girer, **yerelde eklenmez** ("onay bekliyor");
  bağlanınca sunucu kaydı yeniden oynar ve öder.
- Satın alma, günlük ödül, hediye, altınla kurtarma: sunucu gerekir. Bağlantı yoksa
  "Bağlantı yok — işlem yapılmadı" (sahte başarı yok). Zaman aşımında aynı kimlikle 1 tekrar.
- Kuyruk ≤ 50 işlem ve ≤ 60 KB çözüm kaydı parçalarıyla gönderilir; farklı bir hesaba asla
  gönderilmez.

### Hile / risk değerlendirmesi

| Risk | Önlem | Kalan risk |
|---|---|---|
| İstemci altın/can yazar | Kurallar + fonksiyonlar miktar kabul etmez | — |
| Tekrar (replay) | requestId + transaction; TTL sonrası kalıcı alanlar + 30 gün sınırı | — |
| Sahte bölüm tamamlama | Sunucuda çözüm yeniden oynatma, bölüm başına 1 ödül, saat/gün sınırı | Otomatik çözücüyle oynama (yukarıda) |
| İstek seli | Oyuncu başına sınırlar, maxInstances 5 | Başarısız istek seli sayılmaz: App Check gerekir |
| Cihaz saati | Sunucu saati | Çevrimdışı görünüm tahmini |
| Hesap silinmesi | Tespit + yeni misafir + arşiv | Eski bakiye kurtarma akışı henüz yok |
| Çevrimdışı kullanımın bildirilmemesi | — | Değiştirilmiş istemci; sunucu bakiyesi artmaz |
| Saat dilimi oyunu | 20 saat alt sınırı | Günlük talep saati birkaç saat kayabilir |

### Deploy (onaydan sonra; Blaze gerekli)

```bash
npm --prefix functions test                       # saf kurallar
firebase emulators:exec --only auth,firestore,functions --project demo-ball-sort-party \
  "npm --prefix functions run test:emulator && npm --prefix test-rules test"
firebase deploy --only functions,firestore:rules --project ball-sort-party-dev
```
App Check zorlaması: `ENFORCE_APP_CHECK=true` parametresi (varsayılan `false`).
SSV için ayrıca `ECONOMY_ENV=prod` ve `AD_SSV_REWARDS_ENABLED=true` gerekir;
bu iki değer olmadan callback 503 döner ve sunucu bakiyesi değişmez.

## App Check

- Debug derleme + emülatör: Debug sağlayıcı. İlk açılışta cihaz log'una bir debug token
  yazılır; Console → App Check → uygulama → *Manage debug tokens* ile kaydedin. Kurulumlar
  arasında sabit kalması için: `flutter run --dart-define=APP_CHECK_DEBUG_TOKEN=<token>`.
  Token gizlidir, repoya eklenmez.
- Release derleme: Android Play Integrity, iOS App Attest (+DeviceCheck yedeği).
- Emülatör modunda App Check etkinleştirilmez (emülatörler zorlamaz).
- iOS hedefinde `ios/Runner/Runner.entitlements` içindeki
  `com.apple.developer.devicecheck.appattest-environment=production` entitlement'ı
  TestFlight/App Store App Attest akışı için tanımlıdır; genel
  `com.apple.developer.devicecheck` entitlement'ı App Attest için eklenmez.
  Runner hedefinin Debug/Release/Profile ayarları bu dosyayı kullanır.
- Apple Developer provisioning profile'ı Team ID `M8ZPWR5P7D`, bundle ID
  `com.ballsortparty.ballSortParty` ve DeviceCheck/App Attest capability'siyle
  yeniden üretilmelidir. DeviceCheck fallback'i için Apple Developer'da ayrıca
  DeviceCheck private key oluşturulup Firebase App Check sağlayıcısına kaydedilmelidir.
  Yerel makinede uygun provisioning profile yoksa
  otomatik signing ile Xcode bunu hesabından indirmelidir.
- `cloud_bootstrap.dart` önce Firebase uygulamasını başlatır, ardından App Check'i
  etkinleştirir; Auth/Firestore/Functions nesneleri bundan sonra oluşturulur.
  Aktivasyon hatası bulut bağlantısını `not configured` durumuna alır ve oyunu
  çevrimdışı bırakır. App Attest desteklenmeyen cihazlarda SDK'nın
  DeviceCheck fallback'i seçilir.

**Enforcement kapalı.** Kayıtlı token'lar ve gerçek trafik doğrulandıktan sonra açılmalı.

## Kural deploy (yalnızca dev projesi, onaydan sonra)

```bash
firebase deploy --only firestore:rules --project ball-sort-party-dev
```

## Yerel geliştirme (Emulator Suite) — gerçek proje gerekmez

```bash
npm install -g firebase-tools            # bir kez (~200 MB)
firebase emulators:start --project demo-ball-sort-party
flutter run --dart-define=CLOUD=emulator  # Android emülatörü için host 10.0.2.2 otomatik
# Kural testleri:
npm --prefix test-rules install
firebase emulators:exec --only firestore --project demo-ball-sort-party "npm --prefix test-rules test"
```

`demo-` önekli proje kimliği gerçek bir proje değildir; uygulamadaki `demoOptions`
ayrı, isimli bir Firebase uygulamasıyla yalnızca yerel emülatöre bağlanır (iOS'ta yerel
SDK'nın `[DEFAULT]` uygulamayı gerçek projeyle kurmasından etkilenmez). iOS SDK biçim
doğruladığı için API anahtarı biçime uygun bir yer tutucudur, app id kayıtlı iOS app id'sidir.

## Bilinen sınırlar

- **Anonim hesap cihaza bağlıdır.** Apple/Google hesabı bağlanmadan cihaz değişiminde
  veya uygulama silindiğinde bulut kaydı geri yüklenemez. Hesap bağlama altyapısı
  (`AuthService.link`) hazır; Apple/Google giriş eklentileri henüz eklenmedi.
- Kurallar haritadaki her yıldız değerini tek tek doğrulayamaz (döngü yok); bozuk
  değerler istemcide reddedilir ve ekonomiyi etkilemez.
- Firestore transaction'ı ağ ister; çevrimdışıyken değişiklikler yerelde bekler ve
  bağlantı gelince gönderilir. Ağ dinleyicisi yok: yeniden deneme üstel geri çekilmeyle
  (5 sn → en fazla 5 dk), yerel değişiklikte veya uygulama yeniden açılınca olur.
