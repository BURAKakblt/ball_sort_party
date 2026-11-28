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

## Sunucu otoriteli ekonomi (Aşama 2)

Durum: **kod ve emülatör testleri hazır, Cloud Functions deploy EDİLMEDİ** (Blaze planı
gerekir). Fonksiyonlar yokken uygulama yerel ekonomiyle bugünkü gibi çalışır
(`getEconomy` → `not-found` → yerel mod, sessizce).

```
functions/src/economy.json   Fiyat/ödül/hediye tablosu — Dart ile aynı (test/economy/… doğrular)
functions/src/economy.ts     Saf kurallar: fiyat, ödül, can yenilenmesi, hediye, migration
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
| `syncEconomyOps({ops})` | Çevrimdışı kuyruk: eşya/can kullanımı, ilk tamamlama ödülleri |

Firestore: `economy/state` (cüzdan), `economyRequests/{id}` (idempotency), `ledger/{id}`
(her bakiye değişikliği + sonuç bakiyesi). Üçü de istemciye kapalı (kurallar + testler).

Kurallar: her işlem tek transaction (cüzdan + istek kaydı okunur → kural → cüzdan + istek
kaydı + ledger yazılır). Aynı `requestId` tekrar gelirse saklanan sonuç döner (çift ödeme /
çift ödül yok; eşzamanlı tekrarlar dahil). Aynı kimlik farklı işlem için kullanılırsa
`already-exists`. Fiyat/miktar istemciden alınmaz; bilinmeyen alanlar `invalid-argument`.
İki cihaz aynı bakiyeyi harcarsa transaction yalnızca bakiyenin izin verdiği kadarını kabul eder.

### Çevrimdışı davranış (sunucu modu)

- Bölümler oynanır; hamleler/ilerleme cihazda kaydedilir (değişmedi).
- Eşya ve can **kullanımı** çevrimdışı çalışır, kayıtla aynı yazmada kuyruğa girer; sunucu
  kendi bakiyesi boşsa reddeder ve görünüm sunucuya döner.
- İlk tamamlama ödülü kuyruğa girer, **yerelde eklenmez** ("onay bekliyor"); ilerleme
  buluta yüklendikten sonra sunucu doğrular ve öder.
- Satın alma, günlük ödül, hediye, altınla kurtarma: sunucu gerekir. Bağlantı yoksa
  "Bağlantı yok — işlem yapılmadı" (sahte başarı yok). Zaman aşımında aynı kimlikle 1 tekrar.
- Kuyruk farklı bir hesaba asla gönderilmez (hesap uyuşmazlığı → hata durumu).

### Hile / risk değerlendirmesi

| Risk | Önlem | Kalan risk |
|---|---|---|
| İstemci altın/can yazar | Kurallar + fonksiyonlar miktar kabul etmez | — |
| Tekrar (replay) saldırısı | requestId + transaction | — |
| Cihaz saati ile hediye/can | Sunucu saati | Çevrimdışı görünüm tahmini; sunucu düzeltir |
| Sahte bölüm tamamlama | Bölüm buluttaki ilerlemede olmalı, bölüm başına 1 kez, saatte en fazla 30 | İlerleme belgesi istemci yazımlı: hileli istemci tüm bölümleri "temizlenmiş" yazıp hesap başına toplam en fazla ~1.750 altın alabilir (hamle doğrulaması yok) |
| Çevrimdışı kullanımın bildirilmemesi | — | Değiştirilmiş istemci çevrimdışıyken eşyayı tüketip bildirmeyebilir; sunucu bakiyesi artmaz |
| Saat dilimi oyunu | 20 saat alt sınırı + ofset −12…+14 | Günde bir talebin saati birkaç saat kaydırılabilir |

### Yerel veri migration

İlk `getEconomy` çağrısı (ilerleme buluta yüklendikten sonra) cihazdaki bakiyeyi `legacy` olarak
gönderir. Sunucu: altın ≤ 200 + 500 + buluttaki bölümlerin ilk tamamlama ödülleri; can ≤ 5;
her eşya ≤ 10; temizlenmiş bölümler "ödendi" sayılır. Hesap başına bir kez (eşzamanlı iki
cihazda da tek cüzdan). Cihazdaki eski değerler `econ.legacy` içinde yedek olarak kalır;
`player_progress_v1` yedeği de korunur.

### Deploy (onaydan sonra; Blaze gerekli)

```bash
npm --prefix functions test                       # saf kurallar
firebase emulators:exec --only auth,firestore,functions --project demo-ball-sort-party \
  "npm --prefix functions run test:emulator && npm --prefix test-rules test"
firebase deploy --only functions,firestore:rules --project ball-sort-party-dev
```
App Check zorlaması: `ENFORCE_APP_CHECK=true` parametresi (varsayılan `false`).

## App Check

- Debug derleme + emülatör: Debug sağlayıcı. İlk açılışta cihaz log'una bir debug token
  yazılır; Console → App Check → uygulama → *Manage debug tokens* ile kaydedin. Kurulumlar
  arasında sabit kalması için: `flutter run --dart-define=APP_CHECK_DEBUG_TOKEN=<token>`.
  Token gizlidir, repoya eklenmez.
- Release derleme: Android Play Integrity, iOS App Attest (+DeviceCheck yedeği).
- Emülatör modunda App Check etkinleştirilmez (emülatörler zorlamaz).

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
