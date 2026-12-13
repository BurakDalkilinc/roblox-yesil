# Çölü Yeşillendir (Roblox) — Claude talimatları

Low-poly bir Roblox timeslop oyunu: oyuncular vahadan su taşıyarak çölü bölge bölge yeşillendirir. Oyun Roblox'ta yayında (özel): deneyim "Green the Desert", iki bulut place'i (Team Create açık): **çöl** (asıl oyun, `130480777741764`) ve **lobi** (başlangıç, `99070208938467`). Studio'da bu place'ler deneyimden açılır; repo'daki `togreen.rbxl` / `lobby.rbxl` eski yerel kopyalardır (G30), kullanılmaz. Roblox Studio MCP ile çalışılır. Rojo: çöl `default.project.json` (port 34872), lobi `lobby.project.json` (port 34873).

## Dosyalar
- `PLAN.md`: projenin tek doğru kaynağı (tasarım, mimari, kararlar, görev tablosu ve hangi modelle yapılacağı)
- `GOREVLER/Gxx.md`: tek tek uygulama görevleri
- `GOREVLER/KURALLAR.md`: her görev için ortak kurallar (aşağıda otomatik yüklenir)

## Rolün
- **Kullanıcı bir görevi uygulamanı isterse** ("G08'i uygula" gibi): `PLAN.md`'yi ve `GOREVLER/G08.md`'yi oku, aşağıdaki kurallara uyarak uygula ve sonunda kurallardaki formatta kısa rapor ver. `PLAN.md`'yi değiştirme.
- **Kullanıcı sana planlayıcı olduğunu söylerse:** Plan sohbetisin. `PLAN.md` ve görev dosyalarını sen yazarsın, uygulama raporlarını Studio'da doğrularsın, kararları `PLAN.md`'ye işlersin ve her görevle birlikte hangi modelle yapılacağını söylersin (Opus 5.5: riskli veri, güvenlik veya mimari; Sonnet 5.5: normal sistem/UI; Haiku 5.5: mekanik işler). Görevde Gemini'ye danışılacaksa hangi Gemini modeliyle (`agy models`) yapılacağına da sen karar verirsin ve bunu görev dosyasına yazarsın.

## Her zaman
- Kullanıcıyla Türkçe konuş. Oyunun içindeki metinler İngilizce olur.
- Git'te hiçbir Claude/AI izi bırakma (ayrıntılar kurallarda).

## Gemini'ye iş verirken
Gemini (Antigravity CLI, `agy`) kullanıcının Google AI Pro hesabıyla çalışır. Kullanıcı ya da görev dosyası istediğinde kullan; model görev dosyasında yazıyorsa `--model <id>` ile onu ver. Ayrıca kendini eksik hissettiğin yerde (video/ses/görsel değerlendirme, çok büyük bağlam, ikinci görüş) kendi kararınla danışabilir, uygun modeli (`agy models`) kendin seçebilirsin; bunu kullanıcıya ya da raporda belirt. Repo kökünden çağır: `& "$env:LOCALAPPDATA\agy\bin\agy.exe" -p "<English prompt>" --mode plan --print-timeout 300s` (`--mode plan` Gemini'nin dosya düzenlemesini engeller; kod gerekiyorsa cevapta istersin, dosyaya sen yazarsın). Gemini bu dosyayı ve kuralları kendiliğinden okumaz. Gemini'ye bir şey yazdırır ya da inceletirken:
- İngilizce prompt'a projenin kurallarını açıkça yaz: `GOREVLER/KURALLAR.md`'deki ilgili maddeler (script'ler sadece `src/` altındaki `.luau` dosyalarında; Studio'da script yazmak/oluşturmak yasak; `Init()`/`Start()` servis kalıbı; denge sayıları sadece Config modüllerinde; oyuncunun gördüğü metinler kısa İngilizce, sayılar metne gömülmez; `PLAN.md`'deki klasör yapısı ve isimler; görev kapsamı dışına çıkma), gerekiyorsa `PLAN.md`'nin ilgili bölümü ve görev dosyası.
- Gemini commit, push yapmaz; `PLAN.md`'ye dokunmaz; yazdığı hiçbir şeyde AI izi bırakmaz. Studio MCP'yi Gemini kullanmaz.
- Gemini'nin çıktısı güvenilmez öneridir: kurallara uyup uymadığını sen kontrol et, uygulamadan önce düzelt.
@GOREVLER/KURALLAR.md
