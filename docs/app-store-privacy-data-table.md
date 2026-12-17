# App Store Connect veri beyanı kontrol tablosu

Bu tablo, kaynak kodu denetimine dayanır. Mağaza gönderiminden önce kullanılan SDK sürümleri ve Google/Firebase konsol ayarlarıyla yeniden doğrulanmalıdır.

| Alan | Değerlendirme | Kaynakta görülen kullanım | Beyan öncesi not |
| --- | --- | --- | --- |
| Kimlik bilgileri | Evet — anonim kullanıcı kimliği/cihaz kurulumu kimliği | Firebase Anonymous Auth; Firestore `users/{uid}/progress/main` ve `deviceId` | E-posta, ad veya telefon istenmiyor; Apple’ın “user ID/device ID” sınıflandırmasıyla eşleştirilmeli |
| Kullanım verileri | Evet — reklam etkileşimi ve oyun ilerlemesi | Google Mobile Ads; Firestore bölüm/yıldız/oturum ilerlemesi | AdMob’un kendi veri beyanı ve rıza ayarları ayrıca kontrol edilmeli |
| Tanı verileri | SDK düzeyinde muhtemel | Google Mobile Ads, Firebase ve App Check SDK’ları | SDK gizlilik manifestoları ve konsol ayarlarıyla kesinleştirilmeli |
| Konum | Uygulama kodunda yok | Konum API’si veya konum izni bulunamadı | SDK’ların güncel beyanları ayrıca incelenmeli |
| Kişiler, fotoğraflar, ödeme bilgileri | Uygulama kodunda yok | İlgili izin veya özellik yok | Bu alanlar uygulama tarafından istenmiyor |
| Finansal bilgiler / satın alma | Yok | Gerçek para satın alma ve IAP yayın sürümünde kapalı | Gelecekte IAP eklenirse beyan yeniden yapılmalı |
| Takip | Rıza durumuna bağlı reklam işleme | UMP + iOS ATT; uygulama kendi Analytics olaylarını göndermiyor | ATT/UMP ve AdMob hesabındaki kişiselleştirme ayarlarıyla birlikte değerlendirilmelidir |

## Saklama ve silme notu

- Yerel can, altın, oyun oturumu ve ayar kayıtları cihazda tutulur; kullanıcı sıfırlayana, hesabı başarıyla silene veya uygulamayı kaldırana kadar kalabilir.
- Uygulama içindeki iki aşamalı hesap silme akışı, uygulamanın sahip olduğu Firestore ilerleme belgelerini ve anonim Firebase hesabını siler; ardından yerel kayıt temizlenir. İzole test hesabında bu sıra doğrulanmıştır.
- Sunucuya ait ekonomi, satın alma veya denetim/audit belgeleri istemci tarafından silinmez. Böyle bir veri varsa destek üzerinden talep gerekir.
- Firebase ve Google hizmet günlükleri ile yedekleri için doğrulanmamış saklama süresi verilmez; sağlayıcı politikaları ayrıca incelenmelidir.
- Bu tablo hukuki danışmanlık değildir; son App Store Connect beyanı gerçek hesap ayarları, SDK üretici beyanları ve ilgili hukuk danışmanlığıyla doğrulanmalıdır. Bireysel geliştiricinin adres/vergi gibi ek hukuki bilgilerinin hangi mağaza alanlarında zorunlu olduğu ayrıca kontrol edilmelidir.
