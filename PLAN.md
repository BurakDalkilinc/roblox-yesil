# ÇÖLÜ YEŞİLLENDİR — Ana Plan

> Bu dosya projenin tek doğru kaynağıdır. Uygulama sohbetleri bunu okur, **değiştirmez**.
> Plan değişiklikleri sadece planlama sohbetinde yapılır.

## 1. Oyun özeti
- Tür: timeslop / incremental (yavaş ama tatmin edici ilerleme).
- Stil: **low-poly**, canlı renkler (kum: sarı-turuncu, çimen: parlak yeşil, su: turkuaz).
- Hikâye: Çölün ortasında bir vaha var. Oyuncular vahadan su taşıyarak çölü bölge bölge yeşillendirir.
- Kaşıkla başlanır → daha büyük kaplar → en sonda otomasyon (pompa, kanal, fıskiye, yardımcı taşıyıcılar).
- Oyun tek para birimi kullanır: **Yaprak 🍃** (oyun içinde: **Leaves**).
- **Oyun içi dil: İngilizce.** Oyuncunun gördüğü her metin (UI, BillboardGui, ProximityPrompt, bildirimler, Kick mesajları, `DisplayName`'ler) İngilizce yazılır. Roblox otomatik çeviriyle diğer dillere çevirir. Bu yüzden metinler kısa, sade ve çevrilebilir olmalı: kelime oyunu ve argo kullanılmaz, sayılar metne gömülmez (`"Zone 1"` + ayrı sayı etiketi gibi).
  - Plan dokümanları ve commit mesajları Türkçe kalır. Kod tanımlayıcıları (değişken, servis, Id) İngilizcedir.
- Gelir (gamepass vb.) **şimdilik yok**, M4'ten sonra düşünülecek.

## 2. Ana döngü
1. Oyuncu vahadaki suya girer → kabı **otomatik ve zamanla** dolar (kaşık hızlı, büyük kaplar daha uzun).
2. Kuru bir bölgeye yürür → "Dök" aksiyonu (tık / dokunma / gamepad tuşu) → kap boşalır.
3. Dökülen her 1 su = bölgeye +1 su ve oyuncuya +1 Yaprak.
4. Bölgenin su ihtiyacı dolunca bölge **tamamlanır**: tamamen yeşillenir, bitkiler çıkar, bonus Yaprak verilir, komşu bölge açılır.
5. Yaprakla kap / geliştirme alınır → daha uzak ve daha zor bölgeler.

Gerilim: uzak bölgeler hem daha çok su ister hem daha uzun yürüyüş gerektirir. Bu oyuncuyu geliştirmeye, en sonunda otomasyona iter.

## 3. Oyuncu akışı ve sunucu yapısı
Deneyim (experience) **2 place**'ten oluşur:

| Place | Görev |
|---|---|
| **Lobi** (başlangıç place'i) | Oyuncular "parti pedleri"ne girer. Ped 1–4 kişilik. Geri sayım biter veya "Başla"ya basılır → pedin üstündekiler **birlikte** oyun place'ine ışınlanır. |
| **Çöl** (oyun place'i) | Asıl oyun. Her grup kendi **özel (reserved) sunucusuna** gider. |

- Işınlama: `TeleportService:ReserveServer` + tek bir `TeleportAsync` çağrısında tüm grup (`TeleportOptions.ReservedServerId`). Roblox Party özelliğiyle gelenler (`Player.PartyId`) aynı pede yönlendirilebilir (M4).
- Teleport verisinde **ev sahibi (host) UserId** gönderilir = pedi ilk başlatan oyuncu.
- **Kaydetme kuralı:**
  - **Çölün durumu** (bölgelerin ilerlemesi, otomasyon yapıları) → **host'a aittir**. Arkadaşlar host'un çölüne yardım eder.
  - **Kişisel veriler** (Yaprak, sahip olunan kaplar, geliştirmeler) → her oyuncunun kendisine aittir.
  - Tek başına giren oyuncu kendi çölünün host'udur.
- ⚠️ Reserved server ışınlaması Studio'da çalışmaz, yayınlanmış oyun gerekir. Bu yüzden **önce Çöl place'i geliştirilir** ve teleport verisi yoksa oyuna giren ilk oyuncu host sayılır (Studio testi için). Lobi en son (M4) yapılır.

## 4. İlerleme

### 4.1 Kaplar (M1'de ilk 3, M2'de hepsi)
| # | Kap | Oyundaki adı (`DisplayName`) | Kapasite (su) | Dolum süresi (sn) | Fiyat (🍃) |
|---|---|---|---|---|---|
| 1 | Kaşık | Spoon | 1 | 0.5 | başlangıç |
| 2 | Bardak | Cup | 5 | 2 | 12 |
| 3 | Şişe | Bottle | 15 | 3 | 300 |
| 4 | Kova | Bucket | 50 | 4 | 1.000 |
| 5 | Sulama Kabı | Watering Can | 150 | 5 | 6.000 |
| 6 | Bidon | Jerrycan | 500 | 7 | 35.000 |
| 7 | Varil | Barrel | 2.000 | 10 | 200.000 |
| 8 | El Arabası Tankı | Tank Cart | 8.000 | 14 | 1.500.000 |

Satın alınan kap kalıcıdır. Oyuncu sahip olduğu en iyi kabı otomatik kuşanır (ileride seçme eklenebilir).

### 4.2 Karakter geliştirmeleri (M2)
Her birinin seviyeleri vardır, fiyat her seviyede ~1.6x artar.
- **Yürüyüş hızı** (+%8 / seviye, maks 10)
- **Dolum hızı** (dolum süresi -%7 / seviye, maks 10)
- **Taşıma bonusu** (kapasite +%10 / seviye, maks 10)
- **Yaprak çarpanı** (+%10 / seviye, maks 10)

### 4.3 Bölgeler
- Vahanın etrafında halkalar halinde. Halka 1: 4 bölge, Halka 2: 8 bölge, Halka 3: 12 bölge… (M1'de sadece 3 bölge).
- Her bölge **kare karo (tile) ızgarasıdır** (ör. 8x8 low-poly kum karosu). İlerleme arttıkça karolar rastgele sırayla kumdan çimene döner (ay temizleme hissi).
- Bölge kilitliyse etrafında yarı saydam bir sınır vardır. Komşusu tamamlanınca açılır.
- Tamamlanınca: bitkiler/ağaçlar çıkar, bonus = ihtiyacın **%50'si** kadar Yaprak (çöldeki herkese).
- M1 bölge ihtiyaçları (G07 dengesi): Bölge 1 = 150, Bölge 2 = 1.000, Bölge 3 = 5.500. M2'de Bucket 2.000'e çıkınca Bölge 3 = 3.500 yapılacak. Sonraki bölgeler M2'de simülasyonla belirlenecek (sabit ~x2.2 kuralı geçerli değil).
- `Required` değerinin tek kaynağı `ZonesConfig`'tir. ZoneService onu oradan okur.
- Bölge modelleri `ModelStreamingMode = Persistent`'tır. Streaming açıktır ve karo renkleri istemcide çizildiği için bölgeler ekrandan düşmemelidir.

### 4.4 Otomasyon (M3)
- **Kuyu/Pompa:** bir bölgenin yanına kurulur, saniyede X su üretir (o bölgeyi kendi sular).
- **Kanal / boru hattı:** vahadan bölgeye su taşır, yürüme ihtiyacını kaldırır.
- **Fıskiye:** tamamlanmış bölgede durarak komşu bölgeye yavaşça su verir.
- **Yardımcı taşıyıcı (deve / robot NPC):** vaha ile hedef bölge arasında gidip gelir.
- **Pasif gelir:** tamamlanmış bölgeler saniyede Yaprak üretir (meyve ağaçları). Çevrimdışı kazanç: max 8 saat, %50 verim.

### 4.5 Uzun vade (M5)
- Tüm çöl yeşilince **Yeniden Doğuş (Rebirth)**: çöl ve kaplar sıfırlanır, kalıcı Yaprak çarpanı + yeni, daha büyük bir çöl haritası.

## 5. Teknik mimari

### 5.1 Genel kurallar
- **Sunucu otoriterdir.** İstemci sadece "dökmek istiyorum" der. Sunucu kontrol eder: oyuncu bölgede mi, kabında su var mı, bölge açık mı. Para, su ve ilerleme hesapları **yalnızca sunucuda** yapılır.
- RemoteEvent'lere gelen her veri doğrulanır, sıklık sınırı uygulanır (spam koruması).
- Tüm denge sayıları `Config` modüllerinde durur. Kodun içine sayı gömülmez.
- Girdi için **Input Action System** (`InputContext` / `InputAction`) kullanılır, `ContextActionService` / `UserInputService.InputBegan` değil.
- Yürüyüş hızı yükseltmesi için önce `get_best_practices` ile **Character Controller Library** kontrol edilir. `Humanoid.WalkSpeed` sadece o kullanılamıyorsa kullanılır.
- Ses: **Audio API** (`AudioPlayer`, `AudioEmitter`). Eski `Sound` kullanılmaz.
- UI için mobil/PC ayrımı `UserInputService.PreferredInput` ile yapılır.
- DataStore anahtarları **UserId** içerir: `player_<UserId>`, `desert_<UserId>`.
- Her uygulama sohbeti kod yazmadan önce Roblox Studio MCP'de `get_best_practices` çağırmalıdır.

### 5.2 Klasör yapısı (Studio içinde)
```
ReplicatedStorage
  Shared
    Config
      ContainersConfig   (ModuleScript) kap tablosu
      ZonesConfig        (ModuleScript) bölge tanımları, ihtiyaçlar, komşuluk
      UpgradesConfig     (ModuleScript) M2
      GameConfig         (ModuleScript) genel sabitler (dökme menzili, bonus oranı, autosave süresi)
    Util
      Format             (ModuleScript) sayı biçimleme: 1500 -> "1.5K"
      Signal             (ModuleScript) paylaşılan olay sınıfı: Signal.new(), :Connect, :Fire, :Wait (G03)
  Remotes (Folder)
    PourRequest   (RemoteEvent)  istemci -> sunucu
    BuyContainer  (RemoteFunction) istemci -> sunucu
    Notify        (RemoteEvent)  sunucu -> istemci (bildirim / efekt)

ServerScriptService
  Main (Script)  servisleri sırayla başlatır
  Services
    DataService     oyuncu + çöl verisi yükleme/kaydetme, autosave, BindToClose
    SessionService  host'u belirler (teleport verisi veya ilk giren)
    WaterService    dolum (vahada bekleme) ve dökme mantığı
    ZoneService     bölge ilerlemesi, karo renklendirme, açma/tamamlama
    ShopService     kap satın alma (M2'de geliştirmeler)

StarterPlayer
  StarterPlayerScripts
    ClientMain (LocalScript)  controller'ları başlatır
    Controllers
      InputController   Dök aksiyonu (Input Action System)
      HUDController     Yaprak, kap doluluk çubuğu, bölge %'si
      ShopController    mağaza arayüzü

StarterGui
  HUD (ScreenGui), Shop (ScreenGui)

Workspace
  Map
    Ground (Folder)  600x600 kum zemini, tepeler, kayalar
    Oasis (Model)    içinde "WaterArea" (silindir, dolum bölgesi, CanCollide=false, saydam)
    Zones (Folder)
      Zone_1 (Model)  Tiles (Folder, 64 karo, Attribute Index)
                      Bounds (Part, görünmez bölge kutusu, yükseklik 12)
                      Border (Folder, 4 duvar parçası)
                      BillboardGui (Adornee = Bounds) > Label (TextLabel)
                      Attributes: ZoneId, Required, Progress, Unlocked, Completed
      Zone_2 ...
    Shop (Model)    vahanın güneyinde, ProximityPrompt ile açılır
    SpawnLocation
```

### 5.2.1 Config modüllerinin yapısı (G01'de kuruldu)
- `ContainersConfig.List` (sıralı dizi), `ContainersConfig.ById[id]`, `ContainersConfig.GetNext(id)` (son kapta `nil`). Kaşık'ın fiyatı 0.
- `ZonesConfig.List`, `ZonesConfig.ById[id]`.
- `GameConfig`: `PourRange`, `CompletionBonusRatio`, `AutosaveInterval`, `PourCooldown`, `StartingContainer`.
- Harita parçaları normal Part'tır. **ProceduralModel kullanılmaz**, çünkü attribute değişince modeli yeniden kurar ve karo boyamayı (G04) bozar.
- Karolar zeminden 0–0.6 stud yüksektir. Bölge içi kontrolü `Bounds` kutusuyla yapılır, karo yüksekliğine güvenilmez.

### 5.3 Oyuncu durumunu tutma
- Anlık durum (kaptaki su, kuşanılan kap) sunucuda tutulur ve `Player` üzerinde **Attribute** olarak yayınlanır: `Container` (Id), `Capacity`, `FillTime`, `Water`. Yaprak `leaderstats` + Attribute `Leaves`. Yükleme bitince `DataLoaded = true`.
- Workspace attribute'ları: `HostUserId`, `DesertLoaded`.
- Bölge ilerlemesi `Zone_X` modelinde Attribute olarak tutulur: `Progress`, `Required`, `Unlocked`, `Completed`. İstemci UI'ı bunları dinler, ayrı remote gerekmez.

### 5.4 Veri şemaları
```lua
-- player_<UserId>
{ Version = 1, Leaves = 0, OwnedContainers = { "Spoon" }, Upgrades = {}, Stats = { TotalPoured = 0 } }

-- desert_<UserId>  (host'un çölü)
{ Version = 1, Zones = { ["1"] = { Progress = 0, Completed = false } }, Structures = {} }
```

### 5.5 Kayıt sistemi kararları (G02'de kuruldu)
- Arayüz: `DataService` (`ProfileLoaded`, `GetData`, `WaitForData`, `MarkDirty`, `AddLeaves`, `TrySpendLeaves`, `LoadDesert`, `GetDesert`, `MarkDesertDirty`, `SaveDesert`) ve `SessionService` (`DesertLoaded`, `GetHostUserId`, `IsHost`). Diğer servisler sadece bunları kullanır.
- Veri 3 denemede yüklenemezse oyuncu atılır (varsayılan veriyle oyuna almak gerçek kaydın üstüne yazabilir).
- Çöl kilitlenemezse salt okunur açılır. Kilit her ~150 sn'de yenilenir. Studio'da `JobId` boş olduğu için yedek oturum kimliği kullanılır.
- Teknik sabitler (kilit süresi, deneme bekleyişi) DataService'in başındadır. Denge sayıları değildir, Config'e taşınmaz.
- `PlaceId == 0` iken bellek içi mock depo kullanılır.

### 5.5.1 Su ve bölge kararları (G03'te kuruldu)
- Su durumunun tek kaynağı Player attribute'larıdır (`Water`, `Capacity`, `FillTime`). İstemci attribute yazamaz, bu yüzden güvenlidir. Dolum 0.2 sn'de bir yazılır.
- `WaterService:EquipBest(player)` kaptaki suyu yeni kapasiteye göre kısar (yükseltmede su kaybı olmaz, düşürmede olabilir).
- `ZoneService:GetZoneAt` toleranslar çakışırsa en yakın bölgeyi seçer. `ZoneService:AddWater` çöl verisine yazar. `DesertLoaded` olunca kayıtlı ilerleme bölge attribute'larına geri yüklenir.
- Girdi: `ReplicatedStorage/InputContexts/Gameplay` > `Pour` (fare, E, R2, dokunmatik `PourButton`). Basılı tutunca dökme `PourCooldown + 0.05` sn aralıkla tekrarlanır.
- `Notify` yükü: `{ Type = "Poured", Amount, ZoneId }` veya `{ Type = "Error", Key = "Empty" | "NotInZone" | "ZoneLocked" | "ZoneComplete" }`.

### 5.5.2 Bölge görselleri (G04'te kuruldu)
- Karo renkleri **istemcide** (`ZoneController`) çizilir. Sunucu sadece bölge attribute'larını günceller. Karo sırası `Random.new(zoneId)` ile her yerde aynıdır. İstemci, karoların replike olmasını bekler.
- Tamamlanınca: bonus o an sunucudaki herkese verilir, `Notify:FireAllClients({ Type = "ZoneCompleted", ZoneId, Bonus })`, bitkiler `Zone_X/Plants`'e tohumlu konumlarla kurulur, `ZoneService.ZoneCompleted` ateşlenir.
- Görsel sabitler `GameConfig`'tedir: `SandColor`, `GrassColors`, `TileTweenTime`, `PlantsPerZone`, bitki ve kenar ayarları.
- Tabela: `BillboardGui` > `Title`, `Status` (yüzde / "Locked" / "Complete"), `ProgressText`, `ProgressBar`.
- Kilit kenarı sadece görseldir, oyuncu kilitli bölgeye girebilir ama döküm reddedilir. Bu bilinçli bir tercih.

### 5.5.3 Arayüz (G05'te kuruldu)
- Tüm UI stili tek StyleSheet'tedir: `ReplicatedStorage/HUDStyle`. Yeni UI'lar (mağaza vb.) de buna bağlanır, yeni renk/font gerekiyorsa oraya eklenir. Not: Properties penceresi stil değerlerini göstermez, görsel doğrulama ekran görüntüsüyle yapılır.
- Ortak animasyon yardımcıları: `StarterPlayerScripts/UI/UIAnim` (tween, sayı sayma, pop).
- `Notify`'ı sadece `HUDController` dinler. Diğer controller'lar HUD'a ihtiyaç duyarsa HUDController'ın fonksiyonlarını kullanır (ör. `HUDController:Toast(key)`).
- Telefonda Pour butonu zıplama butonunun üstündedir.
- **StyleSheet kural önceliği:** İstemcide kurallar rastgele sırayla gelebilir. Çakışan kurallar `Priority` ile sabitlenir: `.Text` = 0; `.Dark`, `.Round`, `.Leaf`, `.WaterFill`, `.GrassFill` = 1; `.Gray`, `.Green` = 2. Yeni kural eklerken önceliği bilinçli ver.

### 5.5.4 Mağaza (G06'da kuruldu)
- `ShopService`: `BuyContainer` → her zaman `{ Ok, ContainerId? , Error? }`. Error: `Invalid`, `Owned`, `Locked`, `NotEnough`. Kaplar sırayla alınır, oyuncu başına işlem kilidi vardır.
- Player attribute'ları: `OwnedContainers` (virgüllü Id listesi), `TotalPoured`.
- `ReplicatedStorage/InputContexts/Menu` (Priority 2000, Sink) mağaza açıkken döküm tuşlarını yutar. Gameplay Priority 1000'dir. Yeni menüler de aynı Menu context'i kullanır.
- Escape Roblox menüsünü açtığı için mağaza `GuiService.MenuOpened` ile kapanır. `Close` aksiyonu gamepad B içindir.
- ScreenGui katmanları (DisplayOrder): HUD 0, PourButton 0, Shop 5, Notifications 10 (toast, "+N", afiş). Yeni menüler 5 civarında olur, bildirimler her zaman en üsttedir.
- Leaves'i yetmeyen oyuncu gri "Buy" butonuna tıklayabilir, "Not enough Leaves" görür. Karar yine sunucudadır.

### 5.6 Yayın sonrası kontrol listesi (kullanıcı + G07)
- [ ] File > Publish to Roblox, Game Settings > Security > Enable Studio Access to API Services
- [ ] Kalıcılık testi: bakiye oyundan çıkıp girince geri geliyor mu (G02 test 5)
- [ ] Kilit testi: iki sunucuda aynı oyuncu ve aynı çöl
- [ ] Creator Hub'da otomatik veri silme (RTBF) anahtar şablonları: `player_{UserId}`, `desert_{UserId}`

## 6. Kilometre taşları
- **M1 — Oynanabilir çekirdek:** harita iskeleti, vaha, 3 bölge, doldur/dök, Yaprak, 3 kap, mağaza, kayıt.
- **M2 — İlerleme:** 8 kap, karakter geliştirmeleri, halka 1-2 (12 bölge), yeşillenme efektleri, bitkiler.
- **M3 — Otomasyon:** pompa, kanal, fıskiye, NPC taşıyıcı, pasif ve çevrimdışı gelir.
- **M4 — Lobi ve cila:** lobi place'i, parti pedleri, teleport, ses, parçacıklar, UI cilası, Party API.
- **M5 — Rebirth** ve sonraki çöller. Sonra gelir modeli.

## 7. Görev listesi
Görev dosyaları `GOREVLER/` klasöründedir. Sırayla yapılır.

Model önerisi: zor ve riskli işler (veri, güvenlik, mimari) için **Opus 5.5**, normal sistem/UI işleri için **Sonnet 5.5**, basit ve mekanik işler için **Haiku 5.5**.

| Görev | Konu | Model | Durum |
|---|---|---|---|
| G01 | Proje iskeleti, Config modülleri, harita iskeleti (vaha + 3 bölge) | — | ✅ bitti |
| G02 | DataService + SessionService (kayıt) | Opus 5.5 | ✅ bitti (yayın testi bekliyor) |
| G03 | WaterService + InputController (doldur / dök) | Sonnet 5.5 | ✅ bitti |
| G04 | ZoneService (ilerleme, karo yeşillenmesi, açma) | Sonnet 5.5 | ✅ bitti |
| G05 | HUD | Sonnet 5.5 | ✅ bitti |
| G06 | Mağaza (ShopService + ShopController) | Sonnet 5.5 | ✅ bitti |
| G07 | M1 test turu, düzeltmeler ve denge | Opus 5.5 | ✅ bitti |

**M1 durumu: ✅ tamamlandı** (2026-12-10). Kullanıcının yapacağı açık işler:
- [ ] Yayınlama ve 5.6'daki yayın testleri
- [ ] 2 oyunculu test: Studio'da **Test** sekmesi > **Clients and Servers** > oyuncu sayısı 2 > **Start** (MCP araçları bunu başlatamıyor). Kontrol: ortak ilerleme, bonusun ikisine de gelmesi, sonradan girenin yeşil karoları görmesi.
- [ ] Gerçek telefonda deneme: Pour butonunu basılı tutma ve mağaza

## 8. M2 planlaması için girdiler (G07'den)
- **Mesafe gerilimi yok:** M1'deki 3 bölge vahaya eşit uzaklıkta (~22 stud). M2 haritası halkalı olmalı, uzak halkalar gerçekten uzak olmalı.
- **Bucket fiyatı:** 1.000 → 2.000 ve Bölge 3 = 3.500 (M2'nin ilk görevinde).
- **Kap fiyat önerisi** (her kap bir öncekinden 10–25 dk sonra): Bucket 2.000, Watering Can 6.000, Jerrycan ~20.000, Barrel ~75.000, Tank Cart ~300.000. M2'deki uzak bölgeler ve karakter geliştirmeleri eklenince simülasyonla yeniden hesaplanmalı.
- **Oyun hissi gözlemleri:** G07 raporunda yoktu. M2 planlamasından önce kullanıcının oyunu kendisinin oynaması ve gözlemlerini paylaşması en sağlıklı girdi olur.
- **Önerilen ilk M2 görevi:** Rojo kurulumu (script'ler repo'da `.lua` dosyası olarak dursun, GitHub'da okunabilsin).
