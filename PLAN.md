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

- Işınlama: tek bir `TeleportAsync` çağrısında tüm grup, `TeleportOptions.ReservedServerId` (GUID) ile (G30: güncel rehber `ReserveServer` yerine bunu öneriyor; çölde `game.PrivateServerId` bu kimliktir). Roblox Party özelliğiyle gelenler (`Player.PartyId`) aynı pede yönlendirilebilir (M4).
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
| 2 | Bardak | Cup | 4 | 1.5 | 10 |
| 3 | Şişe | Bottle | 7 | 3 | 50 |
| 4 | Kova | Bucket | 11 | 7 | 200 |
| 5 | Sulama Kabı | Watering Can | 16 | 10 | 450 |
| 6 | Bidon | Jerrycan | 22 | 13 | 900 |
| 7 | Varil | Barrel | 29 | 16 | 1.600 |
| 8 | El Arabası Tankı | Tank Cart | 36 | 19 | 2.600 |

Fiyatlar G24'te simülasyonla kesinleşti (60 bölge, 150 su, ~2 saat; bkz. 5.5.21). Kaynak `ContainersConfig`'tir, bu tablo özet.

Satın alınan kap kalıcıdır. Oyuncu sahip olduğu en iyi kabı otomatik kuşanır (ileride seçme eklenebilir).

### 4.2 Karakter geliştirmeleri (M2)
Her birinin seviyeleri vardır, fiyat her seviyede 1.6x artar (G24: `PriceGrowth = 1.6`; taban fiyatlar Walk 40, Fill 40, Carry 60, Leaf 80).
- **Yürüyüş hızı** (+%6 / seviye, maks 5)
- **Dolum hızı** (dolum süresi -%7 / seviye, maks 5)
- **Taşıma bonusu** (kapasite +%10 / seviye, maks 5)
- **Yaprak çarpanı** (+%8 / seviye, maks 5)

### 4.3 Bölgeler
> M2'de yeniden tasarlandı (ayrıntılar 8.2). M1'deki "rastgele karo sırası" ve "kilit/komşu açma" kaldırılıyor.
- **Elmas ızgara:** vaha merkez hücrededir, bölgeler aynı boyutta, **birbirine bitişik** kare hücrelerdir (aralarında boş alan yok). Halka = vahaya Manhattan uzaklığı: Halka 1 = 4, 2 = 8, 3 = 12, 4 = 16, 5 = 20 bölge (toplam 60, G23).
- Her bölge ince bir **karo ızgarasıdır** (öneri 20x20). Su döküldüğü yerde yayılır: oyuncunun bastığı nokta **anında** yeşillenir (ay temizleme hissi, bkz. 8.1).
- **Kilit yok:** her bölgeye baştan dökülebilir. Gerilimi kilit değil mesafe yaratır.
- Bölge, su ihtiyacının **%90'ı** dolunca tamamlanır (`CompletionThreshold`): kalan karolar da yeşillenir, bitkiler/ağaçlar çıkar, bonus = ihtiyacın **%40'ı** kadar Yaprak (çöldeki herkese, G24: `CompletionBonusRatio = 0.4`).
- **Her bölge `Required = 150`** (G24, kullanıcı kararı 9.7). Yayından sonra **düşürülmez** (5.5.6).
- **Döküm yarıçapı (G14, kuruldu):** su sadece döküm noktasının `PourRadius` (28 stud, G24) mesafesindeki karolara gider. Oyuncu bölgenin içine yürümek zorundadır, kenardan tüm bölge doldurulamaz. Ayrıntı 5.5.10.
- `Required` değerinin tek kaynağı `ZonesConfig`'tir. ZoneService onu oradan okur.
- Bölge modelleri `ModelStreamingMode = Persistent`'tır. Streaming açıktır ve karo renkleri istemcide çizildiği için bölgeler ekrandan düşmemelidir.

### 4.4 Otomasyon (M3)
> M3'te kesinleşti (2026-12-10), ayrıntılar bölüm 9. **9.4'teki kullanıcı kararlarıyla değişti:** yapılar serbest yerleştirilir, fıskiyeye vahadan boru döşenir, deve binektir, her bölge 150 su ister. Aşağıdaki maddelerden 9.4'le çelişenler geçersizdir.
- **Pompa:** bir bölgenin kenarındaki yuvaya kurulur, saniyede X su üretir ve o bölgeyi kendi sular. Su pompadan dışa doğru yayılır.
- **Kanal (dolum noktası):** vahadan bir bölgenin kenarına su getirir. Kanalın ucunda küçük bir havuz olur, oyuncu kabını orada doldurur. Elle oynayışta yürümeyi kısaltır.
- **Fıskiye:** tamamlanmış bir bölgeye kurulur, komşu (kenar paylaşan) tamamlanmamış bölgelere sınırdan yavaşça su verir. Yeşil alan kendi kendine yayılır.
- **Taşıyıcı (deve):** vahadaki ahırdan alınır, oyuncunun seçtiği hedef bölgeye su taşıyıp oyuncu gibi döker, geri döner.
- **Pasif gelir:** tamamlanmış bölgeler saniyede Leaves üretir.
- Otomasyonun döktüğü su ve pasif gelir **o an çöldeki herkese** gider (tamamlama bonusu gibi).
- **Çevrimdışı kazanç yok.** Yapılar sadece sunucu açıkken çalışır.

### 4.5 Uzun vade (M5)
- **(2026-12-12: kullanıcı oyun sonu olarak Rebirth yerine "yeşil çölü yaşat"ı seçti, bkz. 11.)** Tüm çöl yeşilince **Yeniden Doğuş (Rebirth)**: çöl ve kaplar sıfırlanır, kalıcı Yaprak çarpanı + yeni, daha büyük bir çöl haritası.

## 5. Teknik mimari

### 5.1 Genel kurallar
- **Sunucu otoriterdir.** İstemci sadece "dökmek istiyorum" der. Sunucu kontrol eder: oyuncu bölgede mi, kabında su var mı, bölge açık mı. Para, su ve ilerleme hesapları **yalnızca sunucuda** yapılır.
- RemoteEvent'lere gelen her veri doğrulanır, sıklık sınırı uygulanır (spam koruması).
- Tüm denge sayıları `Config` modüllerinde durur. Kodun içine sayı gömülmez.
- Girdi için **Input Action System** (`InputContext` / `InputAction`) kullanılır, `ContextActionService` / `UserInputService.InputBegan` değil.
- Yürüyüş hızı yükseltmesi için önce `get_best_practices` ile **Character Controller Library** kontrol edilir. `Humanoid.WalkSpeed` sadece o kullanılamıyorsa kullanılır. (G11: kütüphane Avatar Settings'te elle seçilmeyi gerektirdiği için kullanılmadı, hız sunucuda `WaterService:ApplyWalkSpeed` ile yazılıyor. İleride seçilirse sadece bu fonksiyon değişir.)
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
      StructuresConfig   (ModuleScript) M3: yapı türleri, yuvalar, seviyeler, fiyatlar (G17)
      GameConfig         (ModuleScript) genel sabitler (dökme menzili, bonus oranı, autosave süresi)
    Util
      Format             (ModuleScript) sayı biçimleme: 1500 -> "1.5K"
      Signal             (ModuleScript) paylaşılan olay sınıfı: Signal.new(), :Connect, :Fire, :Wait (G03)
  Remotes (Folder)
    PourRequest   (RemoteEvent)  istemci -> sunucu
    BuyContainer  (RemoteFunction) istemci -> sunucu
    BuyUpgrade    (RemoteFunction) istemci -> sunucu (G11)
    StructureAction (RemoteFunction) istemci -> sunucu: yapı kur / yükselt / kaldır, boru döşe / kaldır (G17–G20)
    BuyMount      (RemoteFunction) istemci -> sunucu: deve al / yükselt (G21)
    MountRequest  (RemoteEvent)    istemci -> sunucu: deveye bin / in (G21)
    Notify        (RemoteEvent)  sunucu -> istemci (bildirim / efekt)

ServerScriptService
  Main (Script)  servisleri sırayla başlatır
  Services
    DataService     oyuncu + çöl verisi yükleme/kaydetme, autosave, BindToClose
    SessionService  host'u belirler (teleport verisi veya ilk giren)
    WaterService    dolum (vahada bekleme) ve dökme mantığı
    ZoneService     bölge ilerlemesi, karo renklendirme, açma/tamamlama
    ShopService     kap satın alma (M2'de geliştirmeler)
    StructureService  M3: yapı kurma/yükseltme, kayıt, otomasyon döngüsü (G17)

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
    Ground (Folder)  1000x1000 kum zemini (G23), tepeler, kayalar (halka 5'in dışında)
    Oasis (Model)    içinde "WaterArea" (silindir, dolum bölgesi, CanCollide=false, saydam)
    Zones (Folder)
      Zone_1 (Model)  (G15'ten beri karo parçası yok; karo merkezi ZonesConfig.GetTileCenter ile hesaplanır)
                      Bounds (Part, görünmez bölge kutusu, 80x12x80)
                      Edges (Folder, 4 ince çarpışmasız sınır şeridi)
                      BillboardGui (Adornee = Bounds) > Panel > Title, Status, ProgressText, ProgressBar
                      Attributes: ZoneId, Ring, Required, Progress, Completed,
                                  Tiles1..Tiles16 (karo durumu, G10), PourPoint (son döküm noktası, G10),
                                  PourAmount, PourSeq (son dökümün miktarı ve sayacı, G12)
      Zone_2 ... Zone_60 (halka 3 = 13..24 G16, halka 4 = 25..40, halka 5 = 41..60 G23)
    Plants (Folder) > Plants_<ZoneId> (G23: bitkiler bölge modelinin dışında, akışla gelip gider)
      (istemcide) Zone_X/Tufts, Zone_X/Plants, yedekte Zone_X/GroundFallback
    ZoneGround (Folder, sadece istemcide, G15) > Ground1..3 (MeshPart, 25 bölgede bir EditableMesh)
    Shop (Model)    vahanın güneyinde, ProximityPrompt ile açılır
    SpawnLocation
```

### 5.2.0 Repo ve Rojo (G08'de kuruldu)
- Rokit 1.2.0 + Rojo 7.7.1 (`rokit.toml`'da sabit). `default.project.json` sadece script kapsayıcılarını eşler: `ReplicatedStorage/Shared` → `src/shared`, `ServerScriptService` → `src/server`, `StarterPlayer/StarterPlayerScripts` → `src/client`.
- Her düğümde ve her alt klasörün `init.meta.json`'unda `ignoreUnknownInstances: true` vardır. Rojo bu ayarı miras bırakmaz, yeni klasörde de eklenmelidir.
- `.gitattributes` kod dosyalarını LF'ye sabitler (`core.autocrlf=true` yüzünden). Script'ler için `.meta.json` yoktur.
- Harita ve UI `togreen.rbxl`'de kalır. Çalışma kuralları `KURALLAR.md` 2a'dadır.
- **İki place (G30):** lobi `lobby.project.json` + `lobby.rbxl`, kodu `src/lobby/server` ve `src/lobby/client`, ortak kod yine `src/shared`. Çöl `rojo serve` **34872**, lobi `rojo serve lobby.project.json --port 34873`. Her Studio penceresi kendi portuna bağlanır.

### 5.2.1 Config modüllerinin yapısı (G01'de kuruldu)
- `ContainersConfig.List` (sıralı dizi), `ContainersConfig.ById[id]`, `ContainersConfig.GetNext(id)` (son kapta `nil`). Kaşık'ın fiyatı 0.
- `ZonesConfig.List`, `ZonesConfig.ById[id]`. G09'dan beri her bölge: `Id`, `DisplayName`, `Ring`, `Cell` (Vector2, X = dünya X, Y = dünya Z), `Required`. Yardımcılar: `GetCenter(def)` (= `Cell * ZoneCellSize`), `GetGridSize()` (kenar başına karo). `ZonesConfig`, `GameConfig`'i require eder.
- `GameConfig`: `PourRange`, `CompletionBonusRatio`, `AutosaveInterval`, `PourRate`, `PourTick` (G32, eski `PourCooldown` kalktı), `StartingContainer`.
- Harita parçaları normal Part'tır. **ProceduralModel kullanılmaz**, çünkü attribute değişince modeli yeniden kurar ve karo boyamayı (G04) bozar.
- Karolar zeminden 0–0.6 stud yüksektir. Bölge içi kontrolü `Bounds` kutusuyla yapılır, karo yüksekliğine güvenilmez.

### 5.3 Oyuncu durumunu tutma
- Anlık durum (kaptaki su, kuşanılan kap) sunucuda tutulur ve `Player` üzerinde **Attribute** olarak yayınlanır: `Container` (Id), `Capacity`, `FillTime`, `Water`. Yaprak `leaderstats` + Attribute `Leaves`. Yükleme bitince `DataLoaded = true`.
- Workspace attribute'ları: `HostUserId`, `DesertLoaded`.
- Bölge ilerlemesi `Zone_X` modelinde Attribute olarak tutulur: `Progress`, `Required`, `Completed`. İstemci UI'ı bunları dinler, ayrı remote gerekmez. Karo bazlı durum için bkz. 5.5.6.

### 5.4 Veri şemaları
```lua
-- player_<UserId>
{ Version = 1, Leaves = 0, LeafFraction = 0, OwnedContainers = { "Spoon" },
  Upgrades = { WalkSpeed = 0, FillSpeed = 0, Carry = 0, LeafBonus = 0 }, Stats = { TotalPoured = 0 },
  Mounts = { Camel = 0 } }  -- G21, Version artmaz (reconcile ekler)

-- desert_<UserId>  (host'un çölü)
{ Version = 3, Zones = { ["1"] = { Progress = 0, Completed = false, Tiles = "" } },
  Structures = { ["<Id>"] = { Kind, Level, X, Z, Yaw, OwnerUserId, Spent } },  -- G19 (v2 yuva kayıtları atılır)
  Pipes = { ["<Id>"] = { AX, AZ, BX, BZ, OwnerUserId, Spent } } }  -- G20, Version artmaz (reconcile ekler)
-- G10: oyuncu ve çöl sürümleri ayrı (PLAYER_DATA_VERSION = 1, DESERT_DATA_VERSION = 2)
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
- Girdi: `ReplicatedStorage/InputContexts/Gameplay` > `Pour` (fare, E, R2, dokunmatik `PourButton`). Basılı tutunca su sabit hızla akar (G32, bkz. 5.5.28).
- `Notify` yükü: `{ Type = "Poured", Amount, ZoneId, Position }` (Position G10'da eklendi) veya `{ Type = "Error", Key = "Empty" | "NotInZone" | "ZoneComplete" }` (G35b: `NoDrySand` kalktı, "NotInZone" metni "Aim at a zone to pour").

### 5.5.2 Bölge görselleri (G04'te kuruldu)
- Karo renkleri **istemcide** (`ZoneController`) çizilir. Sunucu sadece bölge attribute'larını günceller. İstemci, karoların replike olmasını bekler. (Rastgele karo sırası G10'da kalktı, bkz. 5.5.6.)
- Tamamlanınca: bonus o an sunucudaki herkese verilir, `Notify:FireAllClients({ Type = "ZoneCompleted", ZoneId, Bonus })`, bitkiler `Zone_X/Plants`'e tohumlu konumlarla kurulur, `ZoneService.ZoneCompleted` ateşlenir.
- Görsel sabitler `GameConfig`'tedir: `SandColor`, `GrassColors`, `TileTweenTime`, `PlantsPerZone`, bitki ve kenar ayarları.
- Tabela: `BillboardGui` > `Title`, `Status` (yüzde / "Locked" / "Complete"), `ProgressText`, `ProgressBar`.
- Kilit kenarı sadece görseldir, oyuncu kilitli bölgeye girebilir ama döküm reddedilir. Bu bilinçli bir tercih.
- ⚠️ Kilitler (G09) ve rastgele karo sırası (G10) kaldırıldı.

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

### 5.5.5 Elmas harita (G09'da kuruldu)
- 12 bölge, hücre 80 stud, karo 4 stud (toplam 4.800 karo). Numaralar: halka 1 = 1 (1,0), 2 (0,1), 3 (-1,0), 4 (0,-1); halka 2 = 5 (2,0)'dan başlayıp aynı yönde döner, 12 (1,-1)'de biter.
- `GameConfig`: `ZoneCellSize = 80`, `ZoneTileSize = 4`, `ZoneSignMaxDistance = 90`, `PlantsPerZone` 12–19 (G12'de `PlantSets`'e taşındı, bkz. 5.5.8).
- Kilit sistemi tamamen kalktı. `Notify` hata anahtarları: `"Empty" | "NotInZone" | "ZoneComplete"`.
- Çöl verisinin eksik bölgelerini `DataService`'in `reconcile` fonksiyonu varsayılanla ekler.
- Halka 3 için elmasın çevresi boş bırakıldı, tepeler dışarı taşındı.
- Performans (Studio, 4 stud): Heartbeat 0.46 ms, 5.070 primitive. Telefonda FPS henüz ölçülmedi. Sorun çıkarsa `ZoneTileSize = 5` + harita yeniden kurulumu.

### 5.5.6 Döküldüğü yerde yeşillenme (G10'da kuruldu)
- **Karo durumu:** sunucuda karo başına doluluk oranı (0..1). Karo ihtiyacı `q = Required / karoSayısı`. `Progress` tam sayı ve tek doğru kaynaktır, karolar her zaman `Σ oran × q = Progress` olacak şekilde tutulur. Ortak kod: `Shared/Util/TileCodec`.
- **Dağıtım:** su, döküm noktasına uzaklığın karesine göre en yakın dolmamış karolara dağılır (G14'ten beri sadece `PourRadius` içindekilere, bkz. 5.5.10), eşitlikte küçük `Index` önce. Döküm noktası sunucudaki `HumanoidRootPart` konumunun `Bounds`'a sıkıştırılmış halidir. İstemciden konum alınmaz.
- **Tamamlanma:** hedef `ZonesConfig.GetTarget(Required)` = `ceil(Required × CompletionThreshold)` (kayan nokta payıyla). Kabul edilen su hedefi aşamaz. Tamamlanınca tüm karolar dolu sayılır, `TilesK` attribute'ları silinir, kayıttaki `Tiles` boşalır. Tabela ve HUD `Progress / hedef` gösterir.
- **`AddWater(zone, flow, waterAvail, player, position)`** → `(charged, poured, point, reason)` (G35b; eski imza ve 5.5.10 tarihçedir, bkz. 5.5.31).
- **Yayın:** bölge 5x5'lik 16 parçaya bölünür (`ZoneTileChunkSize`). Her parça bir string attribute'tur (`Tiles1..16`), karo başına 1 karakter, 64 seviye (0 kuru, 1–62 kısmi, 63 dolu). Kuru parça nil. Sıra: `PourPoint` → değişen parçalar → `Progress`. Döküm başına ~70–600 B. Yeni Remote yok.
- **Kayıt:** `Zones[id] = { Progress, Completed, Tiles }`. `Tiles` karo başına 2 karakter base64url (4.096 seviye, 800 karakter), tamamlanmış veya boş bölgede `""`. En kötü durumda çöl kaydı ~10 KB. **G39'dan beri 2 stud hücre ve `CellCodec`, çöl `Version 4` (5.5.35).**
- **Normalize** (yükleme, göç, `Required` değişimi): fazla su en az dolu karolardan geri alınır (leke kenardan küçülür). Eksik su önce kısmi karolara, sonra ıslak karolara en yakın kuru karolara gider (leke büyür). Hiç ıslak karo yoksa bölge merkezinden dışa doğru (v1 göçü). `Progress` hedefe kısılır, hedefe ulaşan bölge **bonussuz** tamamlanır. Bu yüzden `Required` değerleri yayından önce sabitlenmelidir (G13).
- **İstemci:** renk karonun seviyesinden gelir: kum → `WetSandColor` (en az `WetSandMinBlend`) → karonun sabit çimen tonu. Döküm dalgası `PourPoint`'ten (`TileWaveSpeed`, en fazla `PourWaveTime`), tamamlanma dalgası `CompleteWaveTime`. İlk çizim ve kayıt yükleme animasyonsuz (`PourPoint` nil).
- Performans (Studio): döküm başına sunucu ~0.3 ms (en kötü 0.8 ms).

### 5.5.7 Karakter geliştirmeleri (G11'de kuruldu)
- `Config/UpgradesConfig`: `List`, `ById`, `GetMultiplier`, `GetPrice` (son seviyede nil), `ClampLevel`, `FloorScaled`, `ApplyLeafBonus`, `AttributeName`. Formül ve fiyat başka yerde yazılmaz. `GameConfig.BaseWalkSpeed = 16`.
- Player attribute'ları: `UpgradeWalkSpeed`, `UpgradeFillSpeed`, `UpgradeCarry`, `UpgradeLeafBonus`. Yüklemede seviyeler 0..MaxLevel'a kısılır, bilinmeyen anahtar silinir.
- `EquipBest` kabın taban `Capacity`/`FillTime` değerine Carry ve FillSpeed etkisini uygular ve yürüyüş hızını da yazar.
- **Kazanç yolu:** oyuncunun **kazandığı** her Leaves `DataService:AwardLeaves` üzerinden geçer (döküm, bölge bonusu) ve Leaf Bonus uygulanır. Kesir `LeafFraction`'da birikir ve kaydedilir. `AddLeaves` ham kalır (test/yönetici), `TrySpendLeaves` çarpandan etkilenmez. `TotalPoured` ve bölge suyu çarpandan etkilenmez.
- `ShopService`: `BuyUpgrade` → `{ Ok, UpgradeId, Level }` veya `Error` (`Invalid`, `NotLoaded`, `Busy`, `Max`, `NotEnough`, `Failed`). Kap ve geliştirme alımları aynı kilidi paylaşır (`withLock`). Test için `ShopService.TryBuyUpgrade`.
- Mağaza: `Containers` / `Upgrades` sekmeleri (`Tab_Upgrades`, `UpgradeTemplate`). Kap kartları Carry/FillSpeed uygulanmış **etkili** kapasite ve dolum süresini gösterir. Yeni toast: `"Max level"`.

### 5.5.8 Yeşillenme efektleri ve bitkiler (G12'de kuruldu)
- **Hepsi istemcide** (`ZoneController`), su/Leaves/karo hesabına dokunmaz. `AddWater` her dökümde `PourAmount` (kabul edilen su) ve `PourSeq` (sayaç) attribute'larını da yazar. Tetikleyici `PourSeq`'tir, çünkü aynı yerde durup dökünce `PourPoint` değişmez ve `AttributeChanged` ateşlenmez. Efekt herkese görünür, yeni Remote yok.
- **Döküm efekti** (`GameConfig.PourFx`): sıçrama (`ParticleEmitter`) + zeminde genişleyip solan koyu disk (yarıçap = min(14, 3 + 0.6×√su)). 8+8 nesnelik havuz, döngüsel yeniden kullanım. Karo değişmese de görünür (uzak bölgede ilerleme hissi).
- **Çimen öbekleri** (`GameConfig.Tufts`): her bölgenin karoları `ZoneId` tohumlu karıştırılır, ilk 120 karo bir öbek (basık yarı gömülü Ball), bunların 24'ü ek çiçek alır = **144 parça/bölge** (bütçe 150, tamamlanmış bölgede de aynı). Öbek merkezi karo sınırını en çok 1.6 stud aşar. Seçim lekenin kenarına bakmaz (kenar sürekli kayar). Karo dolunca büyüyerek çıkar, kayıt yükleme / sonradan giren animasyonsuz. Klasör: istemcide `Zone_X/Tufts`, sunucuya ve kayda girmez. G15'te tek yüzeye geçilince kaldırılabilir.
- **Tamamlanma:** `ZoneController` `Completed` attribute'unun canlı değişimini dinler (`PourPoint` doluysa canlı): bölge ortasında yaprak + ışıltı patlaması, bitkiler küçükten büyür. `Notify`'ı hâlâ sadece HUD dinler.
- **Bitkiler:** `PlantsPerZone` kalktı, yerine `GameConfig.PlantSets[ring]` (`Count`, `Weights`, `SizeScale`). Halka 1: Tree/Bush/Flower, 1x. Halka 2: ayrıca Palm ve FruitTree, 1.35x. Halka 3 için `[3]` eklenir. Tür seçimi tohumlu (ağırlıklı).
- **Bonus bildirimi:** `ZoneCompleted` artık her oyuncuya `FireClient` ile kendi aldığı (Leaf Bonus uygulanmış) `AwardLeaves` değeriyle gider. Yük şeması aynı.
- **Karo yüksekliği:** G09'daki 0.2–0.6 basamaklar uzaktan kesik çizgi veriyordu, tüm karolar 0.2–0.34 aralığına sıkıştırıldı.
- **Parça bütçesi (12 bölge tamam, istemci):** karo 4.800 + öbek 1.728 + bitki 729 = 7.518 (G09: 5.070, +2.448). Heartbeat 0.35 ms, bellek 2.291 MB (Studio). Telefon FPS'i hâlâ ölçülmedi.
- Gerçek 2 oyunculu testte (sonradan giren) öbek ve bitkilerin animasyonsuz kurulması tekrar kontrol edilmeli (G12'de `Start()` ikinci kez çağrılarak simüle edildi).

### 5.5.9 M2 dengesi (G13'te kuruldu)
- Simülasyon (repo dışında, Config dosyalarından okur): tur = dolum + 0.1 + 2 × mesafe / hız + dökme süresi (G32'den beri kap / `PourRate`) + 1.5 sn. Oyuncu bölgenin en yakın kenarı ile yeşil cephenin ortasında döker. Açgözlü satın alma (biriktirme süresi + fiyat / gelir artışı). Bölge sırası 1 → 12.
- Ölçülen mesafeler (su kenarından, stud): halka 1 en yakın kenar 22 / orta 62; halka 2 köşegen 39 / 95; halka 2 düz (5, 7, 9, 11) 102 / 142.
- Sonuç: Cup 1.3 dk, halka 1 28.8 dk (hedef ~25, Zone 5'i 12 dk altında tutmak için kabul edildi), 12 bölge 87.2 dk, en uzun bölge 11.6 dk (Zone 5), ortalama alım aralığı 2.2 dk, karo/döküm 2.7–22.
- Kap alımları (dk): Cup 1.3, Bottle 8, Bucket 16, Watering Can 29, Jerrycan 48, Barrel 68. Tank Cart M3'e kalır.
- M2 sonunda oyuncu: Barrel, geliştirmeler 8/9/8/8, gelir ~31.500 Leaves/dk, elde ~256K Leaves. Model sabitlerine duyarlılık: toplam 79–98 dk.
- Mağazada Fill Speed seviye 0'da "0%" yazar (G13 düzeltmesi).
- G14 sonrası (yarıçap ile) yeniden ölçüm: toplam 94.4 dk, halka 1 ~32 dk, en uzun bölge 11.9 dk (5.5.10). Yukarıdaki G13 sayıları yarıçapsız modelindir.

### 5.5.10 Döküm yarıçapı (G14'te kuruldu)
- `GameConfig.PourRadius = 16` (stud; **G24'te 28**, en büyük tek döküm 54 su bölge içinde sığar). `ZoneService` sadece karo merkezi döküm noktasına bu mesafedeki karoları aday alır (sıralama ve eşitlik kuralı aynı). Döküm noktası hâlâ sunucudaki karakterden alınıp `Bounds`'a sıkıştırılır, bölge dışında duran oyuncu için yarıçap sıkıştırılmış noktadan ölçülür.
- Kabul edilen su = `min(floor(amount), hedef - Progress, floor(yarıçaptaki boş yer))`. Sığmayan su kapta kalır, Leaves sadece kabul edilen su için verilir. Kısmi kabulde toast yoktur.
- `AddWater` dönüşü: `(accepted, point, reason)`. Kabul 0 ise `reason` = `"ZoneComplete"` (bölge bitti / hedef doldu), `"NoDrySand"` (yarıçapta boş yer yok) veya `"Invalid"`. `WaterService` `NoDrySand`'i bildirir, diğerlerini `ZoneComplete` diye. Toast: `"Move to dry sand"`. **(G35b'de kalktı, bkz. 5.5.31.)**
- Yarıçap kapsamı: tam daire ~50 karo, bölge kenarında ~25, köşede ~12. Zone 12'de Barrel + Carry 10 (4.000 su) ortada tamamen sığar, köşede ~3.000 sığar. Tank Cart (M3, 8.000 su, Carry ile 16.000) Zone 12'de ~67 karo ister: M3'te büyük dökümler birkaç dökümde bitecek veya yarıçap büyütülecek.
- `normalize`, kayıt biçimi ve `Version` değişmedi. Islak disk en çok 14 stud (`RingMaxRadius`), yarıçapın içinde.
- **Denge:** model, oyuncunun cepheye en fazla `PourRadius` uzakta durmasını varsayar (duruş = max(kenar, cephe − K×16), temel K = 0.5). Sonuç: toplam 94.4 dk (K 0–1 için 90–99), halka 1 ~32 dk, en uzun bölge 11.9 dk (Zone 5). Tek Config değişikliği: Zone 5 `Required` 6.400 → 6.000.
- Açık: %90'a yakın dağınık kuru karoları oyuncunun bulabilmesi gerçek oyunda gözle kontrol edilmeli (testte sunucu tarafında simüle edildi). Gerekirse sonra kuru bölgeleri gösteren ipucu.

### 5.5.11 Low-poly zemin (G15'te kuruldu)
- **(G39'da değişti: bölge başına opak MeshPart ve EditableImage dokusu, bkz. 5.5.35.)** Karo parçaları (4.800) haritadan kalktı. Karo merkezi `ZonesConfig.GetTileCenter(def, index)` ile hesaplanır, sunucu ve istemci aynısını kullanır. Eski parça merkezleriyle birebir aynı. Oyuncu `Ground/Sand` üstünde yürür.
- İstemci tüm bölgeleri **tek bir ortak EditableMesh**'te çizer (`workspace/ZoneGround/Ground1`, çarpışmasız). Bölge başına mesh denenmedi, çünkü istemcinin editable bütçesi mesh **sayısına** göre doluyor (~8 mesh). Mesh başına üçgen sınırı 20.000: 24 bölge = 19.200 üçgen, sığıyor. 25. bölgede kod otomatik ikinci mesh açar.
- **Konum (G23b):** motor EditableMesh köşelerini MeshPart'ın CFrame'ine göre olduğu gibi çizer, mesh'i ortalamaz. Köşeler her mesh grubunun sınır kutusu merkezine göre **yerel** yazılır ve parça o merkeze konur. (G23'te 3 mesh'e bölününce merkezler kaydı ve yeşil 40–200 stud kaymış çiziliyordu.)
- Karo başına 2 üçgen, düz (faceted) gölgeleme, köşe yüksekliği 0.12–0.34, köşeler yatayda ±0.9 kaydırılmış. Tohum köşenin dünya koordinatıdır, bu yüzden bölgeler arasında çatlak olmaz.
- Renk: karo başına bir renk ID'si, sadece değişen karolar yazılır. Pop animasyonu sadece renktir (kısa parlama, `PopFlash`). Bitkiler sabit `ZoneGround.BaseHeight` yüksekliğine dikilir.
- `GameConfig.ZoneGround` (`MeshEnabled`, `BaseHeight`, `HeightJitter`, `CornerJitter`, `Seed`, `PopFlash`, `FallbackThickness`). `TilePopHeight` silindi.
- **Yedek yol:** mesh kurulamazsa (bütçe, hata, `MeshEnabled = false`) bölge düz renkli `GroundFallback` parçası alır, rengi ilerlemeyle kumdan çimene kayar. Oyun bozulmaz.
- Performans (Studio, 12 bölge tamam): istemci parçası 7.518 → 2.719. EditableMesh ~4–5 MB. Zemin kurulumu bir kez 77–97 ms, döküm başına güncelleme < 0.2 ms. 24 bölge tahmini: ~4.600 parça, ~8–10 MB.
- Açık (kullanıcı): telefonda mesh geliyor mu (`ground mesh failed` uyarısı), FPS ve leke kenarının görünüşü. Yayında **Enable Mesh / Image APIs** açılmalı (5.6).

### 5.5.12 Halka 3 (G16'da kuruldu)
- Zone 13–24, `Ring = 3`. Hücreler: 13 (3,0), 14 (2,1), 15 (1,2), 16 (0,3), 17 (-1,2), 18 (-2,1), 19 (-3,0), 20 (-2,-1), 21 (-1,-2), 22 (0,-3), 23 (1,-2), 24 (2,-1). Modeller Zone_5 klonu, `Tiles` klasörü yok.
- `Required` **geçici** (G22 kesinleştirir): 120K, 150K, 190K, 240K, 300K, 380K, 480K, 600K, 750K, 950K, 1.2M, 1.5M.
- `PlantSets[3]`: Count 16–22, SizeScale 1.6, Palm ve FruitTree ağırlıklı. `Ground/Sand` 720x720, tepe/kaya çakışması yok.
- Eski 12 bölgelik kayıtlar `reconcile` ile 24 bölgeye tamamlanır, `Version` aynı.
- Yürüme (vaha kenarından): çapraz bölgelerin merkezi ~161, düz bölgelerin (13, 16, 19, 22) merkezi ~222, en uzak köşe ~265 stud.
- Performans (Studio, 24 bölge tamam): istemci 5.680 parça, zemin tek mesh (24/24), kurulum 311 ms, döküm güncellemesi 0.42 ms. Telefon ölçülmedi.
- Not: `ZoneSignMaxDistance = 90`, aynı anda 2–4 tabela görünebilir (cila).

### 5.5.13 Yapı altyapısı (G17'de kuruldu)
- `StructuresConfig`: Pump, Camel, Canal, Sprinkler, hepsi `MaxLevel = 5`. Kurma fiyatı 50K / 150K / 250K / 400K, seviye başına ×1.8. Etkiler `Levels[L]`: Pump `WaterPerSecond` 20→125, Camel `Capacity` 2K→10K + `Speed` 12→20, Canal `FillBonus` 0→%100, Sprinkler `WaterPerSecond` 10→60. **Sayılar geçici (G22).**
- Yuvalar `Workspace/Map/StructureSlots`: `Pump_<ZoneId>`, `Canal_<ZoneId>` (bölgenin vahaya en yakın noktası, 6 stud içeride, ±8 stud yana), `Sprinkler_<ZoneId>` (bölge ortası), `Camel_1..3` (vahanın kuzeydoğusundaki `Oasis/Stable`). Yuva Part'ında `Level` attribute'u (0 = boş). Tamamlanan bölgenin bitkileri yuvalara 6 stud yaklaşmaz.
- `StructureService`: `StructureAction` `{ SlotId, Level? }` → `{ Ok, SlotId, Level }` veya `{ Ok = false, Error }`. `Level` istemcinin gördüğü seviyedir, farklıysa ücretsiz `"Changed"` ret (iki oyuncu aynı anda yükseltirse ikincisi görmediği fiyatı ödemesin). Hatalar: `NotLoaded`, `ReadOnly`, `Invalid`, `TooFar`, `MaxLevel`, `ZoneNotComplete`, `Changed`, `NotEnough`, `Busy`, `Failed`. Oyuncu kilidi (0.5 sn) + yuva kilidi. `DataService:IsDesertReadOnly()` eklendi.
- Kayıtta haritada olmayan veya bozuk yapılar uyarıyla atlanır, kayıttan silinmez. Yanlış `Kind` yuvanınkiyle düzeltilir.
- **İşleyiciler:** `src/server/Services/Structures/<Kind>.luau` → `{ Init(service)?, Tick(structure, dt), OnChanged(structure)? }`. `structure`: `SlotId, Kind, Level, Stats, Slot, Position, ZoneId, Zone, Model, State`. Tick 1 sn'de bir, pcall'lı. Yardımcılar: `GetStructures(kind?)`, `GetStructure`, `GetSlot`, `AwardAll(amount)`, `StructureChanged` sinyali.
- `ZoneService:AddAutoWater(zone, amount, origin, useRadius) -> (accepted, reason?)`. Yarıçapsız modda origin bölge kutusuna sıkıştırılır (fıskiye komşuya sınırdan döker). Sadece `PourPoint` yazılır, `PourSeq` artmaz: dalga yapıdan başlar, sıçrama/ıslak disk çıkmaz. 1'den küçük miktarı reddeder, kesirler işleyicide biriktirilir. Leaves vermez, ödül `AwardAll` ile.
- İstemci: prompt'lar istemcide, tuş **F** / gamepad **Y**. Panel ekranın alt ortasında, Menu InputContext'i. Yeni toast'lar: "Move closer", "Only in your own desert", "Complete the zone first", "Already upgraded", "Built!", "Upgraded!".
- Açık: yayında kalıcılık testine yapılar eklenmeli (5.6).

### 5.5.14 Pompa ve fıskiye (G18'de kuruldu)
- `Structures/Pump.luau`: kendi bölgesine yarıçapsız `WaterPerSecond × dt`, kabul edilen `AwardAll`. Bölge bitince durur.
- `Structures/Sprinkler.luau`: tamamlanmış bölgeden kenar komşusu bitmemiş bölgelere eşit bölerek, ortak sınırdan döker. Bölgesi bitmemiş fıskiye sessizce bekler, bölge bitince başlar.
- `ZonesConfig.GetNeighbors(def)`: kenar paylaşan bölgeler, Id sıralı, vaha yok.
- Kesir birikimi `State`'te (pompa tek, fıskiye komşu başına), üst sınır 3 sn'lik su. Bölge veya komşu bitince sıfırlanır.
- Yuva attribute'ları: `Working` (bool), `Status` (kısa İngilizce metin: "Working", "Zone complete", "No dry neighbors", "Complete this zone first"), fıskiyede `Targets` (komşu adları). Panelde `StatusLabel`.
- Modeller: pompa taş kaide + depo + su çarkı + boru, fıskiye kaide + direk + dönen 4 kollu baş. Sunucu `Rotor` modeli ve `FxSpout` noktası kurar. İstemcide `StructureFxController` parçacıkları ve dönüşü `Working`'e ve kamera uzaklığına (220 stud) göre açar.
- **Süre tablosu (geçici sayılarla):** L1 pompa (20/sn) Zone 5'i 4.5 dk, Zone 12'yi 71 dk, Zone 13'ü 90 dk, Zone 24'ü 18.8 saatte bitirir. L5 (125/sn) Zone 13'ü 14 dk, Zone 24'ü 3 saatte. L1'in geri ödemesi 41.7 dk (çalışırken).
- **Ekonomi bulgusu (G22):** pompa sadece kendi bölgesini doldurup durduğu için Zone 1–9'da kendi fiyatını hiç geri ödemez. Elle döküm (M2 sonu ~523 su/sn) pompadan çok hızlı. Pompanın değeri pasif gelir, kalabalık çöl ve halka 3'tür.
- **Performans sorunu:** 20 kaynak aynı anda çalışırken Studio istemcisi 39 fps (yapısız 60). Sebep her saniye 20 bölgeye karo yayını ve istemci yenilemesi → **G18b**. Sunucu tick'i ~10 ms/sn, şimdilik sorun değil.

### 5.5.15 Otomasyon yayını (G18b'de kuruldu)
- Otomasyonun karo yayını bölge başına en çok `GameConfig.AutoPublishInterval` (3 sn) aralıkla yapılır. `Progress`, veri ve kayıt hemen güncellenir. Oyuncu dökümü bekleyen otomasyon parçalarını kendi yayınına katar, tamamlanma ve kayıt yükleme bekleyeni siler.
- İstemci sadece değişen `TilesK` parçalarını çözer. Otomasyon karoları dalgasız, anında boyanır. Dalga ve parlama sadece oyuncu dökümünde (`PourSeq`) ve tamamlanmada. Öbekler kameraya `AutoAnimDistance` (250) içindeyse büyüyerek çıkar.
- **Kural:** ortak zemin mesh'ine her karede yazmak ~3 ms/kare tutar (motor mesh'i yeniden yükler). Yeni zemin efektleri mesh'e her karede yazmamalı.
- Sonuç: 20 kaynakta otomasyonun istemci payı ~4.5 → ~0.3 ms/kare. Telefonda ölçülmedi.
- `ZoneController.Prof`: `workspace.ZoneGround`'a `Profile = true` yazılınca `Prof_*` ölçüm attribute'ları yayınlanır (teşhis kancası).
- Açık: sunucuda `applyWater` her çağrıda 800 karakterlik kayıt metni üretiyor (tick ~10 ms/sn). Gerekirse kayıt anında tembel kodlanır.

### 5.5.16 Serbest yerleştirme (G19'da kuruldu)
- Yuvalar, `Oasis/Stable` ve Camel kalktı. Yerleştirilen türler: Pump, Sprinkler, Canal (Canal'ın davranışı yok, "Coming soon"). Çöl `Version 3`, eski yuva kayıtları sessizce atılır.
- `StructuresConfig`: `Footprint`, `MaxCount` (Pump 12, Sprinkler 8), `Levels[L]` = `Radius` + `WaterPerSecond`. Pump 50K, yarıçap 10→18, 20→125 su/sn. Sprinkler 400K, yarıçap 18→30, 40→200 su/sn. ×1.8 seviye fiyatı. **Geçici (G22).** `StructuresConfig.ValidatePlacement` istemci ve sunucuda aynı kural: bölge (taban alanın merkezi ve 4 ucu bir bölgede), `PlaceDistance`, çakışma, sınır, fiyat.
- Model kurucular `Shared/Util/StructureModels.luau` (hayalet ve sunucu aynı modeli kullanır). Modeller `Map/Structures/<Id>`, `Persistent`.
- `StructureAction`: `{Action="Place", Kind, X, Z, Yaw}` → `{Ok, Id, Level}`; `{Action="Upgrade", Id, Level?}`; `{Action="Remove", Id}` → `{Ok, Id, Refund}`. Hatalar: NotLoaded, ReadOnly, Invalid, Outside, TooFar, Overlap, Limit, MaxLevel, Changed, NotOwner, NotEnough, Busy, Failed. Kaldırma sadece kurana, harcamanın %50'si iade (**G24'te %100**, `RefundRatio = 1`, kullanıcı onayı; Leaf Bonus'suz), panelde iki basışla onay.
- İşleyici `structure` alanları: `Id, Kind, Level, Stats, Position, Yaw, Radius, OwnerUserId, Model, State`. Sinyaller: `StructureChanged`, `StructureRemoved(id, kind)`. Sprinkler işleyicisi Pump'ınkini kullanır.
- `ZoneService:AddAreaWater(center, radius, amount)`: dairenin değdiği bütün bölgelerin daire içindeki kuru karolarına, merkeze en yakından. Daire dolunca `"AreaFull"`, durum "Area complete". G18b seyrek yayını geçerli.
- Yapı konunca taban alan + `PlantClearance` içindeki bitkiler silinir (kayıttan yüklemede de).
- İstemci: `PlacementController`, `Placement` InputContext ve ekranı. Bilgisayarda fare + tık, R döndürür, Q/Esc iptal. Telefonda Place/Rotate/Cancel düğmeleri Pour'un yerinde. Mağazada "Structures" sekmesi.
- Açık (kullanıcı, telefon): ilk "Place" dokunuşunda bir kez görülen iptal, dünyaya dokunarak onay, FPS.
- G22 notu: erken bölgelerde daire saniyeler içinde dolar. Yapı başına "işi bitirme süresi" ve kaldır–yeniden kur döngüsü (%50 kayıp) birlikte düşünülmeli.

### 5.5.17 Boru (G20'de kuruldu)
- `PipeService` (yeni). `StructureAction` isteklerinden `PlacePipe`/`RemovePipe`'ı devralır, kilit ortak. Yapı ve boru kimlikleri aynı ad alanında (`StructureService:NewId`).
- `StructuresConfig.Pipe`: uzunluk 4–32 stud, 50 Leaves/stud, `SnapDistance` 1.5, `ConnectDistance` 2, `SourceRadius` 3, `MaxPipes` 150, `OasisX/Z` + `OasisWaterRadius` 18 (sunucu açılışta `WaterArea` ile karşılaştırır). **Sayılar geçici (G22).**
- Kural tek yerde, `StructuresConfig.ResolvePipe` (istemci ve sunucu aynı). A bir uca yapışır ya da vaha kaynağında olmalı. B yakın uca yapışır. Sınırlar: harita, uzunluk, oyuncuya 60 stud, sudan geçmeme, `MaxPipes`, fiyat `ceil(uzunluk × 50)`.
- İstekler: `{Action="PlacePipe", AX, AZ, BX, BZ}` → `{Ok, Id, AX, AZ, BX, BZ, Cost}` (yapışmış koordinatlar). `{Action="RemovePipe", Id}` → `{Ok, Id, Refund}` (kuran, G24'ten beri %100). Hatalar: NotLoaded, ReadOnly, Invalid, NoStart, Outside, TooShort, TooLong, TooFar, Water, Limit, NotOwner, NotEnough, Busy, Failed.
- Ağ: her değişiklikte (aynı karedekiler toplanır) uçlar düğümlere birleşir, vaha düğümlerinden BFS yapılır. Kesişen hatlar birleşmez. Yapı, bağlı bir düğüm `Footprint + ConnectDistance` içindeyse bağlıdır. `Connected`: `structure.Connected` (işleyiciler), yapı modelinin attribute'u (istemci) ve boru modelinin (`Map/Pipes/<Id>`) attribute'u + rengi. Yazan: `StructureService:SetConnected`.
- Pompa ve fıskiye bağlı değilse "Not connected", su dökmez. Kayıt: `desert.Pipes`, `Version` 3'te kaldı.
- İstemci: boru modu `PlacementController`'da. Zincir döşeme, uca tıklayarak başlangıç seçme, Remove (iki basış), Done. Bağlı boru mavi, bağlısız gri, yapının bağlanma halkası (yeşil/turuncu), "Connected!" toast'u, panelde "Connect a pipe from the oasis". Placement context'ine `Done` (Enter / L1) ve `Remove` (X / Y). Mağazada Pipe kartı.
- Performans: 150 parça + 20 yapı, sunucuda ağ hesabı ~0.9 ms, istemcide 450 parça.
- Açık: gamepad gerçek kumandayla denenmedi. Uzunluk/fiyat etiketi gözle doğrulanmadı. `ConnectDistance` küçük gelebilir (G22). "Connected!" toast'u kayıt yüklenince bir kez çıkabilir.

### 5.5.18 Kanal ve deve (G21'de kuruldu)
- **Kanal:** `Structures/Canal.luau` sadece `Working`/`Status` ("Ready" / "Not connected") yazar, su dökmez. Model sekizgen taş havuz, bağlı değilken su yüzeyi gizli, içinde görünmez `FillArea` (6×3.4×6).
- **Dolum:** `WaterService.fillStep` kaynakları vaha + bağlı kanallar olarak toplar. Kanal listesi sunucudaki `StructureService`'ten gelir. Kanal sorgusu sadece 12 stud içinde oyuncu varsa yapılır. Kanalda dolum `× (1 + FillBonus)`. Birden çok kaynakta en yüksek bonus (toplanmaz).
- **Deve:** `MountsConfig` (Camel, `MaxLevel` 5, fiyat 20.000 × 2^(seviye−1), hız ×1.5 → ×2.5, geçici). Oyuncu verisi `Mounts.Camel`, attribute `MountCamel`. `DataService:GetMountLevel/SetMountLevel`.
- **Satın alma:** `BuyMount` RemoteFunction, `ShopService`'te aynı kilit. Mağazada Upgrades sekmesinin sonunda "Camel" kartı.
- **Binme:** `MountService` + `MountRequest` RemoteEvent (argümansız, 0.5 sn bekleme). `Mounted` attribute'u, kayda girmez, ölünce ve yenilenince sıfırlanır. `WaterService:ApplyWalkSpeed` bineği çarpar.
  - Model karaktere kaynaklı, çarpışmasız `CamelMount`. `HipHeight` +2.6. İstemcide hafif sallanma (`MountController`, 120 stud).
  - Girdi: `Gameplay.Mount` (C, gamepad X, dokunmatik `MountButton` Pour'un solunda). Binerken dökme ve doldurma serbest.
- Açık: 2 istemcili test (başkasının devesini görme) ve gamepad gerçek cihazla denenmedi. Karakter deve üstünde ayakta (oturma pozu yok, cila). **G38'de çözüldü (5.5.34).**

### 5.5.19 Pasif gelir (G22'de kuruldu)
- `ZonesConfig.RingIncome` (halka 1 = 2, 2 = 8, 3 = 25 Leaves/sn, **geçici, G23**). Her bölge tanımına `Income` bu tablodan dolar. `GameConfig.IncomeInterval = 1`.
- `IncomeService`: saniyede bir tamamlanmış bölgelerin `Income` toplamını `StructureService:AwardAll` ile çöldeki herkese verir (kendi Leaf Bonus'uyla). Salt okunur çölde de akar. Kayıttan yüklenen tamamlanmış bölgeler de üretir.
- `workspace` attribute'u `IncomePerSecond` (Leaf Bonus'suz, otomasyon suyu dahil değil). HUD'da `LeavesCounter/IncomeLabel` ("+X/s", 0 ise gizli, yerleştirme çubuğu açıkken gizli). Tamamlanmış bölgenin tabelasında `ProgressText` = "+X/s".
- HUD sayaç animasyonu düzeltildi: sık güncellemede ekrandaki değerden devam eder.
- **M3 test turu** (G22): M3'ün bütün sistemleri birlikte çalışıyor, kayıt (mock) birebir geri geliyor. Kod hatası bulunmadı (sayaç hariç).

### 5.5.20 Halka 4–5 (G23'te kuruldu)
- 60 bölge: halka 4 = Zone 25–40, halka 5 = Zone 41–60. Numaralar kuralla üretilir (`(n,0)`'dan başlar, halka 2–3 ile aynı yön), eski Id'ler değişmedi. Yeni bölgeler `Required = 150`, `RingIncome[4] = [5] = 25` (geçici), `PlantSets[4]`, `[5]`.
- `Ground/Sand` 1000x1000, tepe/kayalar halka 5'in dışına taşındı. Görünmez duvar yok, kum payı var.
- Zemin 3 mesh (`Ground1..3`: 25 + 25 + 10 bölge), `FallbackZones 0`.
- **Akış:** bölge modelleri `Persistent` olduğu için bitkiler `Map/Plants/Plants_<ZoneId>`'ye taşındı (akıştan çıkabilsin). `StreamingTargetRadius` 1024 → 240. `Map/Oasis` ve `Map/Shop` `Persistent`.
- **Öbek gizleme:** `GameConfig.Tufts.ShowDistance` 170 / `HideDistance` 210 (histerezis), 0.5 sn'de bir kontrol, yaklaşınca kare başına 48 karo kademeli kurulur.
- Performans (60 bölge tamam, Studio): istemci parçası vahada 4.942, halka 5 ucunda 2.886 (gizlemesiz ~15.400 olurdu), 60 fps.
- **Yürüme (vaha kenarından):** halka 4 merkezleri 208–302, halka 5 merkezleri 270–382 stud. Halka 5 ucuna boru 12 parça, 375 stud (~18.8K Leaves, mevcut fiyatla).
- Açık (kullanıcı): mesh sınırlarına (Zone 25/26, 50/51) ve halka 5 bitkilerine gözle bakmak. Telefonda akış hissi (uzak tepe/bitki belirmesi). Kamera uzaklaşınca uzak bölgeler öbeksiz görünür.

### 5.5.21 Denge (G24'te kuruldu)
> Bu bölümdeki sayılar geçerlidir. 4.x ve 5.5.x'teki eski sayılarla çelişirse bu bölüm kazanır. Kaynak her zaman Config modülleridir.
- **Bölgeler:** 60 bölgenin hepsi `Required = 150`. `CompletionBonusRatio = 0.4` (bonus 60). `PourRadius = 28`.
- **Pasif gelir:** `RingIncome` kalktı, `GameConfig.ZoneIncome = 0.02` Leaves/sn her tamamlanmış bölge (60 bölgede 1.2/s). Küçük sayılar için `Format.Rate` (10'un altında en çok 2 ondalık): HUD, tabela "+0.02/s", mağaza ve yapı paneli.
- **Kaplar:** 4.1 tablosu. **Geliştirmeler:** 4.2 (`MaxLevel 5`, eski kayıtlardaki 6–10 yüklemede 5'e iner).
- **Deve:** taban 300, ×1.5 (300 … 1.518). Hız ×1.25, 1.4, 1.55, 1.7, 1.85.
- **Yapılar** (`CostGrowth 1.6`, `RefundRatio 1`, `MaxCount` 12 / 8 / 4):
  - **Pump:** 150 Leaves. Yarıçap/su: L1 28/0.3, L2 31/0.45, L3 34/0.6, L4 37/0.8, L5 40/1.
  - **Sprinkler:** 400 Leaves. Yarıçap/su: L1 40/0.7, L2 42/1, L3 44/1.3, L4 46/1.6, L5 48/2.
  - **Canal:** 500 Leaves. FillBonus 0.1, 0.25, 0.5, 0.75, 1.
  - **Boru:** 2 Leaves/stud, `ConnectDistance 6`.
  - Pompa birikimi en az 1 su (hız 1'in altında da döker).
- **Simülasyon sonucu (temel oyuncu):** 60 bölge 106.7 dk. Farklı oyuncu tipleri 105–121 dk. En uzun bölge 4.9 dk (Zone 1). İlk alım 0.9 dk, alımlar arası en uzun boşluk 7.1 dk.
- **Otomasyonun yeri:** halka 4–5'te kanal + elle oynamak bir bölgeyi 2.3–2.6 kat hızlandırır, halka 1'de elle daha hızlı. Asıl döngü yapıları bitmiş kümeden sonrakine taşımaktır (bu yüzden iade %100).
- **Oyun içi ölçümler** simülasyonla ±%20 içinde. Halka 1'de elle +%19 (gerçek tur ~1 sn daha uzun, toplama etkisi ~+%8).
- **Açık gözlemler:**
  - Fıskiye L1 dairesi bölge köşelerinde ~17 su bırakır, oyuncu köşelere 5 tur atar. Cila önerisi: kuru yer ipucu veya L2+ köşelere uzanır.
  - Mağazadaki kanal kartı en üst seviyenin bonusunu (+100%) gösteriyor.
  - Gerçek oyuncu testinde bakılacaklar: tur ek süresi, son kuru karoları bulmak, oyuncunun kanalı fark edip kullanması, boru döşeme süresi.

### 5.5.22 Sadece kuru yer ve kuru yer ipucu (G25'te kuruldu)
- **(G35b'de değişti, bkz. 5.5.31; `DryCheckRadius` kalktı.)** `GameConfig.DryCheckRadius = 6`: oyuncu dökümünde (`AddWater`) döküm noktasının 6 stud içinde dolmamış karo yoksa `NoDrySand` ("Move to dry sand"). Kuru karo varsa su eskisi gibi `PourRadius` (28) içindeki en yakın kuru karolara gider. Otomasyon (`AddAreaWater`) değişmedi.
- Deve binektir, binen oyuncu `PourRequest` → `AddWater` yolundan döker, kural ona da uygulanır. `ZoneService:AddAutoWater` hiçbir yerden çağrılmıyor (G17 kalıntısı, ileride temizlenebilir).
- **Kuru yer ipucu:** bölge ilerlemesi `GameConfig.DryHint.Threshold` (0.75) oranını geçince seviyesi 0 olan karolar `DryHint.Color`'a (250,170,80, turuncu kum) boyanır. Islanınca kendi rengine geçer. Eşik anında tek `BatchSetValues`, kare başına maliyet yok. Kullanıcı rengi onayladı. Fıskiye köşeleri bu ipucuyla çözülür.
- Ölçüm: Zone 1 elle eski kuralla 212 sn (15 tur), yeni kuralla 175 sn (11 tur). Yeni kural oyunu uzatmadı, her tur tam kap dökülüyor. Denge sayıları değişmedi.
- Açık: gerçek oyuncuda "Move to dry sand" sık çıkarsa `DryCheckRadius` 8'e çıkarılabilir. Tepeden güneşte ipucu rengi biraz soluk.

### 5.5.23 Tabela ve UI cilası (G26'da kuruldu)
- **Tabela seçimi:** `ZoneController` `GameConfig.ZoneSignInterval` (0.4 sn) aralıkla sıralar, en çok `ZoneSignMaxVisible` (2) tabela açık kalır. Sıra: içinde durulan bölge, sonra tamamlanmamışlar, sonra en yakınlar. Diğerlerinin `BillboardGui.Enabled`'ı kapanır.
- **Mağazada kanal kartı** alınacak seviyenin (L1) bonusunu gösterir.
- **"Connected!" toast'u** sadece oyuncunun son kurma/boru isteğinden sonraki `ConnectedToastWindow` (15 sn) içinde çıkar, kayıt yüklemede çıkmaz.
- **Telefon:**
  - Placement düğmeleri, mağaza kapatma ve sekmeler en az 40–44 px.
  - `ToastHolder` genişliği 0.3 (Mount düğmesine taşmasın).
  - Placement açılışında `PlacementInputGrace` (0.4 sn) girdi yok sayılır. Bu, "ilk Place iptal" hatasına karşı **tahmine dayalı** bir önlem, gerçek telefonda doğrulanmadı.
- 4 ekran boyutunda (iPhone 7, iPhone 16 Pro Max, iPad, 1080p) çakışma yok.
- **Açık (G31, gerçek cihaz):**
  - telefonda ilk Place;
  - gamepad gezintisi (B ile kapatma, L1 Done);
  - `PipeLabel`'a gözle bakmak;
  - tabelada "+0.02/s".
- **Öneri:** telefonda mağaza başlığını küçültmek (tek seferde ~1.5 kart görünüyor).

### 5.5.24 Ses (G27'de kuruldu)
- `AudioController` (istemci) + `AudioConfig`. Kullanılan Audio API nesneleri: `AudioPlayer`, `Wire`, `AudioDeviceOutput`, `AudioEmitter`. Eski `Sound` yok, yeni remote yok. Sesler başta yüklenir. Ses başına art arda sıklık ve eş zamanlı sayı sınırlı.
- **Çalan sesler:**
  - **doldurma:** `Water` artarken;
  - **dökme, yeşillenme pop'u, bölge tamamlama:** G12 efektleriyle aynı çağrıda (`ZoneController`). Tamamlama yakında 3D, uzakta sessiz 2D;
  - **satın alma:** mağaza, yerleştirme, yükseltme;
  - **hata:** `Notify` hata bildiriminde. `AudioController` `Notify`'ın ikinci dinleyicisidir. Mağaza/yerleştirme toast'ları sessiz;
  - **fıskiye/pompa döngüleri:** yakındaki en çok 3'er çalışan yapı.
- **Kapalı (kullanıcı beğenmedi, `Enabled = false`):** çöl rüzgârı, vaha şelalesi, kuşlar. Id'ler `AudioConfig`'te duruyor. Vahada şu an döngü sesi yok. G29'un canlı vaha suyu için daha yumuşak bir ses aranabilir.
- **Kaynak:** sesler Creator Store'da ProSoundEffects yüklemesi. Liste `RAPORLAR/G27.md`'de.
- **Parçacık:** satın almada karakterden 8 yaprak çıkar (`GameConfig.PurchaseFx`).
- **Açık (G31):** telefonda ses ve performans, 2 oyunculu 3D ses.

### 5.5.25 Birinci şahıs ve elde kaplar (G28'de kuruldu)
- `StarterPlayer.CameraMode = LockFirstPerson`. `CameraController` (istemci):
  - **Fare:** mağaza veya yerleştirme açıkken görünmez bir Modal düğme imleci serbest bırakır.
  - **Nişangâh:** ortada; menü açıkken gizli.
  - **Devedeyken:** `Humanoid.CameraOffset` (0, 0.4, 0.6). Deve parçaları her karede görünür tutulur, çünkü Roblox karakterin içindeki `CamelMount`'u birinci şahısta gizliyordu.
- **Yerleştirmede kuşbakışı:**
  - Kamera 0.35 sn'de oyuncunun üstüne çıkar ve yürürken izler. Tekerlek veya iki parmakla sınırlı yakınlaşır.
  - Kurunca, Done ve iptalde birinci şahsa döner.
  - Kuşbakışında karakter elle görünür yapılır.
  - Yerleştirme açıkken `ProximityPromptService.Enabled = false`, mağaza prompt'una yanlışlıkla tıklanmasın.
  - Ayarlar `GameConfig`'te.
- **Kap modelleri:**
  - `ReplicatedStorage/Assets/Containers/<Id>` (8 model, low-poly, SmoothPlastic, Bottle cam). Her birinde `Grip` ve `Spout` attachment'ı var.
  - `HeldItemController` her oyuncunun `Container` attribute'una göre istemcide bir kopya kurar (çarpışmasız, Anchored, her karede `PivotTo`). Sunucuda model ve yeni remote yok. Kameradan 150 stud'dan uzak karakterlerinki güncellenmez.
  - Tutuş: `Hand` (çoğu), `Chest` (Barrel), `Push` (Tank Cart, önde itilen el arabası).
  - Kendi kabın birinci şahısta kameraya bağlı görünüm modeliyle sağ altta görünür.
  - Test için `HeldItemRig` etiketli modeller de kap tutabilir.
- **Dökme eğilmesi:** `Water` (kap değişmeden) azalınca kap eğilir (0.12 + 0.18 + 0.25 sn). Açı 60°, asılı kaplarda daha az (Tank Cart 18°). Başka oyuncularınki de eğilir.
- **G29 kancası:**
  - ~~`HeldItemController.OnPour`~~ G35b'de kalktı: akış ve eğilme `Pouring` / `PourAim` attribute'larına bağlı (5.5.31).
  - `HeldItemController:GetSpout(owner)`.
- Deve modeli: boyun uzadı, baş göz hizasının altına (5.8 stud) kalktı, kulak eklendi.
- Performans: 60 fps, kare başına < 0.1 ms.
- **Açık:**
  - kollar kaba değmiyor (Barrel/Tank Cart'ta eller havada; ileride IKControl);
  - bilgisayarda Camel düğmesi sağdaki kabın üstüne biniyor;
  - imlecin gerçekten serbest kaldığı, telefon ve gamepad gerçek cihazda bakılacak (G31).

### 5.5.26 Su görselleri (G29'da kuruldu)
- `WaterFxController` (istemci) + `Util/WaterArc`. Sayılar `GameConfig.WaterFx`'te. Yeni remote yok, ortak zemin mesh'ine yazılmaz.
- **Akan su:** G35b'den beri `Pouring` / `PourAim`'e bağlı (5.5.31).
  - Kabın `Spout`'undan yere parabol `Beam` + aynı yolu izleyen damlalar + yerde sıçrama.
  - Kapasiteyle ölçekli (`t = (sqrt(kapasite) − 1) / 5`, huzme 0.12–1.2 stud, düşme 6–10 stud önde).
  - Oyuncu başına tek, havuzlu akış (en çok 6). Kameradan 150 stud'dan uzakta çizilmez.
  - Ön akış yok, eğilmeyle birlikte sunucu kabulünden sonra başlar.
- **G12 uyumu:** `ZoneController` sıçrama/ıslak disk/ses noktasını akışın değdiği yere kaydırır (`WaterFxController.GetImpact`).
- **Canlı vaha:**
  - `Oasis/Water` istemcide saydam. Yerine ayrı bir `EditableMesh` yüzey (24x24 hücre) konur, dalga köşe yüksekliği ve rengiyle.
  - 12 Hz, sadece kamera 140 stud'dan yakınken.
  - Suya girince halka dalga (en çok 4) ve sıçrama. Vaha sesi kapalı kalıyor.
- **Fıskiye ve pompa** (`StructureFxController`):
  - Fıskiye namlu başına kavisli huzme + damla. Menzil yarıçap × 0.92, uç daire kenarına düşer, `Rotor`'la döner.
  - Pompa kalın akış + dipte sıçrama.
  - `Working` false iken kapalı, 220 stud kuralı korundu.
- **Performans (Studio):**
  - Döküm ve 20 yapıda kare süresi değişmedi (~22 ms bazda, Studio gürültülü).
  - Vaha güncellemesi kare başına ~0.19 ms.
  - 8 fıskiye + 12 pompada eşzamanlı ~600–700 parçacık, telefonda sıkı olabilir. İlk ayar: `WaterFx.Fountain.DropRate`, `SplashRate`, `Pump.DropRate`.
- **Açık:**
  - telefon ölçümü (G31);
  - 8 kabın gerçek sunucu dökümüyle tek tek denenmesi;
  - kanal havuzu canlandırması;
  - huzmeye akış dokusu (yeni asset gerekir).
- **Teşhis:** `workspace.WaterFx`'e `Profile = true` yazılınca `Prof_Pour` ve `Prof_Oasis` yayınlanır.

### 5.5.27 Lobi (G30'da kuruldu)
- **Lobi place'i:** `lobby.rbxl`. Küçük vaha meydanı, 4 ped, başlık "Green the Desert" (öneri) ve "How to play" tabelası. Varsayılan kamera.
  - Servisler: `PadService`, `LobbyTeleportService`. Kontrolcüler: `PadController`, `FriendsController`, `LobbyHUDController`.
  - Remote'lar: `PadAction`, `JoinFriend` (RemoteFunction, "List"/"Join"), `Notify`. InputContext `Lobby` (X/B/Y).
- **Pedler:** `LobbyConfig`'te 4 ped, her biri en çok 4 kişi, geri sayım 15 sn (sonradan gelen sıfırlamaz). Start sadece pedin host'unda. Host pedden inince sıradaki ilk basan host olur. Sunucu doğrular, sıklık sınırı var.
- **Güvenli host:**
  - `Shared/Util/SessionStore` MemoryStore'da `ReservedServerId` → host + davetliler tutar (TTL, çöl açıkken yenilenir, kapanınca silinir). `SessionService` reserved sunucuda (`PrivateServerId ~= ""` ve `PrivateServerOwnerId == 0`) host'u buradan okur. Kayıt yoksa ilk giren host olur ve kaydedilir.
  - TeleportData host için kullanılmaz. Reserved olmayan sunucuda (Studio) bugünkü gibi ilk giren host.
- **Diğer:**
  - "Join friend": aktif çöldeki arkadaşa katılma.
  - Dolu çöl (4) → "Full", lobiye geri.
  - Aynı host'un aktif çölü varsa oraya gidilir (oturum kilidi).
  - Party: sadece partisinden birinin geri saydığı pedde yer varsa oraya konur.
  - `Shared/Util/SafeTeleport`: `TeleportInitFailed`'da yeniden dener.
- **Çöl:** HUD'da "Lobby" düğmesi, onay paneli ve L / Select kısayolu (`LobbyController`, remote `ReturnToLobby`). Fare kilitli olduğu için panel var.
- **Studio:** `DesertPlaceId` boşken lobi sahte ışınlanma yapar ("Teleport (Studio)"). MemoryStore mock'la denendi.
- **Açık (G31):**
  - gerçek ışınlama, MemoryStore, Join friend, Full ve oturum kilidi yayında denenecek;
  - 2 oyunculu durumlar (host devri, başkasının pedini başlatamama, Party) sadece kod incelemesiyle kontrol edildi.
- **Öneri:** `SessionStore` ve `SafeTeleport` ServerStorage'a taşınabilir (gizli bilgi yok).

### 5.5.28 Kontroller: Tab mağaza, nokta, basılı dökme (G32'de kuruldu)
- **Mağaza:** `Gameplay/Shop` aksiyonu: Tab, gamepad **R1**, telefonda `StarterGui/ShopButton` (Pour'un üstünde). Her yerden açılır/kapanır, tezgâh prompt'u da çalışır. Roblox `PlayerList` gizli. Başka menü veya yerleştirme açıkken Tab bir şey yapmaz.
- **İmleç:** `CameraController` birinci şahısta `MouseIconEnabled = false`. Menü veya yerleştirme açıkken imleç görünür.
- **Dökme:** `GameConfig.PourRate = 10` su/sn (kullanıcı onayladı), `PourTick = 0.25` sn.
  - İstemci basılıyken her tikte istek yollar.
  - Sunucu oyuncu başına birikmiş hak tutar (en çok 5 su, yeni basış 2.5 ile başlar), tam sayı döker. İstekler arası en az 0.1 sn. Hile testi: kare başına istekle fazla su yok.
  - (G35b'de kalktı, 5.5.31.) Süren dökümde kuru yer kontrolünün yarıçapı büyür: `DryCheckRadius` + o dökümde dökülen suyun diski (en çok `PourRadius`, `ZoneService:GetDryCheckRadius`, `AddWater`'ın `streamPoured` parametresi). Aynı döküm sayılması için aynı bölge, 0.6 sn içinde ve disk içinde olmak gerekir. Yerinde dökülen kap eskisi gibi bir diske yayılır.
  - Hata uyarıları en çok 1.5 sn'de bir. Basılı tutuşta kap boşaldıysa "Empty" çıkmaz.
- **Efekt:**
  - `TiltHold` 0.35 sn (G35b'de kalktı, eğilme `Pouring`'e bağlı).
  - Sıçrama, ıslak disk ve ses bölge başına en çok 0.5 sn'de bir (`PourFx.MinInterval`), aradaki su efekt boyuna eklenir.
- **Ölçüm:** sunucu `AddWater` tik başına ~0.24 ms. İstemci boyama ~3.5 ms/sn. Birleştirme gerekmedi.
- **Denge:** Zone 1 ~175 → ~189 sn. 60 bölge tahmini ~118 dk (simülasyon), gerçek oyunda ~127 dk. Hedef içinde.
- **Açık (G34):** telefonda Shop düğmesi, gamepad'de R1 ve devedeyken dökme gerçek cihazda denenmedi.
- **Not:**
  - Studio testi gerçek kayıtla yapılır (bulut place). Testten önce yayındaki oyun kapalı olmalı, yoksa veri kilitli kalır.
  - G32 testleri gerçek kayda biraz su ve ~200 Leaves ekledi.

### 5.5.29 Grafik cilası (G33'te kuruldu)
- **Işık (Studio nesneleri, çöl place'i):**
  - `Lighting`: ClockTime 15.5, GeographicLatitude 25, Brightness 2.6, sıcak Ambient/OutdoorAmbient, ShadowSoftness 0.3.
  - `Atmosphere`: Density 0.33, Haze 1.3, sıcak Color/Decay.
  - `Bloom`: 0.35 / 20 / 1.5.
  - `SunRays`: 0.05.
  - `ColorCorrection`: Saturation 0.14, Contrast 0.06.
  - `Terrain/Clouds`: Cover 0.32.
  - `Sky` değişmedi.
  - `Lighting.Technology` MCP'den okunamıyor. Kullanıcı Studio'da kontrol eder (öneri ShadowMap).
- **Uzak manzara:** `Map/Scenery` (Persistent): `FarFloor` 6000x6000 (oynanabilir kumun altında), 44 kum tepesi ve 18 iki katlı mesa, toplam 81 parça. Hepsi Anchored, çarpışma/sorgu/dokunma/gölge kapalı. Kenarda duvar yok, oyuncu eskisi gibi kenardan düşebilir.
- **Bitkiler:**
  - `ZoneService`'te yeni türler `TallGrass`, `Shrub`, `Bloom`, tohumlu renk sapmasıyla (`GameConfig.Visuals.PlantTint`).
  - `WindController` (istemci): kameraya 70 stud içindeki en yakın 30 bitki, 15 Hz, tek `BulkMoveTo`, ≤0.035 rad. `Growing` attribute'lu bitkileri atlar, zemin mesh'ine yazmaz.
- **Kum detayı:** `ZoneController` kuru karoların %10'una taş, dal ya da kemik koyar (tohumlu, 130/165 stud histerezis, CanQuery=false). Karo ıslanınca kaybolur. Zemin köşe rengiyle rüzgâr izi yapılmadı (G18b riski).
- **Ayar:** `GameConfig.Visuals` (`Wind.Enabled/MaxPlants`, `Rubble.TileFraction/ShowDistance`). Telefonda ağır gelirse buradan azaltılır.
- **Ölçüm (Studio):** vahada parça 1.722 → 1.897, kare ort. 16.8 → 18.2 ms (60 fps sınırında, fark çözülemiyor), rüzgâr 0.1–0.8 ms/tik. Emülatör kabul edilebilir. Gerçek telefon G34'te.
- **Lobi:** ışık henüz kopyalanmadı (lobide ClockTime 14.5, eski Atmosphere, ColorCorrection ve Clouds yok).

### 5.5.30 Kap cilası (G35'te kuruldu)
- **Modeller:** `Assets/Containers` altında 8 yeni model (Spoon, Cup, Bottle, Bucket, WateringCan, Jerrycan, Barrel, TankCart).
  - Sabit parçalar `UnionAsync` ile 1–2 parçaya birleştirildi, model başına 3–5 parça.
  - Hepsinde `Grip` ve `Spout`, Barrel ve TankCart'ta ayrıca `GripL` / `GripR` var (G36).
  - Barrel açık ağızlı yağmur fıçısı.
  - WateringCan, Jerrycan ve TankCart'ta yan gösterge penceresi.
  - Su parçalarında `LenAxis` attribute'u.
- **`HeldItemController`:** hepsi istemcide, mevcut attribute'lardan, herkeste.
  - **Su seviyesi:** `Water / Capacity`.
  - **Hareket:** yürüme ve koşu sallanması, dururken nefes. Devedeyken sallanma 0.35 ölçekli.
  - **Dolum:** daldırma, Barrel ve TankCart'ta `Shake`.
  - **Dökme:** kademeli eğim (en çok 60°), boşalınca silkeleme.
  - **Efektler:** damlalar, yeni kap pop ve ışıltı, geliştirme parlaması. Kayıt yüklemede oynamaz (`ReadyAt`).
  - **Birinci şahıs:** `ViewLean` / `ViewAngle` / `ViewDrop`.
- **Config ve ses:**
  - `GameConfig.HeldItem.Sway` kalktı, yerine `GameConfig.Visuals.Held` geldi (Walk, Level, Dip, Shake, Drips, Pop, Upgrade, Containers).
  - `AudioConfig`: `ContainerNew` ve `UpgradeShine` mevcut asset'leri kullanır, yeni ses yok.
- **Teşhis:** `workspace.HeldItems` üzerinde `Profile = true` olunca `Prof_*` yazılır.
- **Ölçüm:** Studio'da 4 sahiple ~0.26 ms/kare (hedef 0.2, Studio şişkin). Yetmezse `DetailDistance` düşürülür. Gerçek istemci ölçümü G34'te.
- **Açık:**
  - başka oyuncunun kabında daldırma/silkeleme ve kanaldan dolum gözle denenmedi;
  - boş kap silkelemesi hafif (`Visuals.Held.Shake`).

### 5.5.31 Nişanlı dökme (G35b'de kuruldu)
- **İstemci (`InputController`):** nişangâhtan ışın atar, zemin noktasını `PourRequest` ile yollar. Erişim `GameConfig.PourReach = 14`. Daha uzağa ya da gökyüzüne bakınca bakış yönünde 14 stud'daki nokta kullanılır. `GetAim` / `IsPouring`.
- **Sunucu (`WaterService`):**
  - noktayı doğrular (tip, NaN, sonsuz);
  - erişimin ötesindekini `PourReach + PourReachSlack`'e kısar;
  - Y'yi kendisi belirler;
  - G32 birikmiş hakkı korunur, `PourRate = 3`, `PourTick = 0.25`.
- **Leke:** `GameConfig.PourSpotTiles` 2x2 karo (8x8 stud), `ZonesConfig.GetSpotTiles` sunucu ve istemcide ortak, `ZoneService:GetSpot`.
- **Su:**
  - `AddWater(zone, flow, waterAvail, player, position) -> (charged, poured, point, reason)`.
  - Sadece lekeye sığan su harcanır. Dolu lekede hiçbir şey harcanmaz ve uyarı çıkmaz.
  - Kesir **bölge başına** birikir: toplam düşülen su = toplam `Progress` artışı.
  - Çok oyunculu durumda kesri 1'e tamamlayan oyuncu 1 suyu öder (en çok 1 su fark).
- **Çoğaltma:** sunucu `Pouring` (bool) ve `PourAim` (Vector3) Player attribute'larını yazar (`PourStopDelay`), su harcanmasa da.
  - Kap eğilmesi `Pouring`'e bağlı (`HeldItemController:IsPouring` / `GetTilt`, G36 kolları `GetTilt`'i izleyebilir).
  - Akış ağızdan `PourAim`'e (`WaterFx.Pour.RateRef`), ıslak disk leke boyunda (`PourFx.RingRadius`).
- **Kaldırılanlar:**
  - `DryCheckRadius`, `GetDryCheckRadius`, `streamPoured`;
  - `NoDrySand` ve "Move to dry sand";
  - `HeldItemController.OnPour`, `HeldItem.TiltHold`;
  - eski akış ve disk ayarları.
  `PourRadius` sadece hiçbir yerden çağrılmayan `AddAutoWater`'da kaldı.
- **Nişan göstergesi:** yapıldı, kullanıcı istemedi, silindi.
- **Ölçüm:**
  - sunucu döküm isteği ~0.17 ms;
  - istemci boyama ~1.7 ms/sn;
  - efektif hız nişan gezdirmeye bağlı, 2.0–2.5 su/sn.
- **Denge:** Zone 1 ~229–243 sn, 60 bölge ~168–181 dk (gerçek oyun tahmini). Kullanıcı kararı: değişiklik yok, hedef ~3 saat (9.7).
- **Açık (G34):**
  - gerçek 2 istemciyle başkasının akışını görme;
  - telefon ve gamepad'de nişanla dökme.
- **Değişmeyenler:** otomasyon, kayıt biçimi, `DryHint`, tamamlanma eşiği (%90).

### 5.5.32 Eller (G36'da kuruldu)
- **Yaklaşım B:** birinci şahısta kameraya bağlı **görünüm kolları**, avatarın ten rengi, klasik tişörtü ve sert kol aksesuarlarıyla. A (gerçek kol) denendi: omuz kameraya çok yakın, ekranın köşesini dev bir kol kaplıyor.
  - Tek elli kaplarda sağ kol, Barrel ve TankCart'ta iki kol.
  - Dökme, daldırma ve sallanmayı takip eder.
  - Kuşbakışında gizlenir.
- **Başkalarında ve kuşbakışında kendinde:**
  - `IKControl`, Position + Pole tipi (Transform tipi R15 bilek sınırı yüzünden 0.35 stud boşluk bırakıyordu).
  - El ve tutma noktası arası en çok 0.04 stud (3 avatar, 8 kap).
- **Kap artık gövdeye bağlı, ele değil.** Kol IK ile kaba uzanır, yetişmezse kap omza doğru çekilir. `GameConfig.HeldItem` içindeki `World` değerlerinin anlamı değişti. Yeni `HeldItem.Arms`, kap başına `HandR` / `HandL`.
- Yeni remote ve sunucu değişikliği yok.
- **Ölçüm:** 4 oyuncuda `HeldItemController` ~0.25 ms/kare, kolların payı 0.01 ms.
- **Açık:**
  - katmanlı giysi birinci şahıs kollarında görünmüyor;
  - TankCart'ta öne eğilme yok;
  - birinci şahısta Barrel ve TankCart HUD paneliyle biraz çakışıyor;
  - devedeyken kol pozu (G38);
  - telefonda maliyet (G34).

### 5.5.33 Yapı cilası (G37'de kuruldu)
- **Seviye modelleri (`StructureModels`):** üç kademe. Lv1–2 tahta ve ip, Lv3 taş ve demir çember, Lv4–5 bakır ve çelik. Lv5'te yapı başına ~30 parça.
  - Hayalet ve sunucu aynı kurucuyu kullanır.
  - Pompa çarkı (eskisi gibi) ve Lv4–5 yan depo taban alanın ~1 stud dışına taşar, çarpışma kuralı değişmedi.
- **Hareket (`StructureFxController`):**
  - pompa kolu ve çark, depodan sıçrama;
  - fıskiye başı seviyeyle hızlanır;
  - kanalda dalga ve giriş akışı;
  - boşta yavaşça durur.
  - `BulkMoveTo` ile güncellenir: ≤60 stud her 3. karede, 60–150 stud her 6. karede, 150'den uzakta hareket yok. Parçacık ve huzme 220'ye kadar.
- **Boru akışı (`PipeFxController`, yeni):** bağlı ve yakın borularda vahadan yapıya `Beam` ile kayan doku (motorun `smoke_main.dds`'i, ince). Yön, sunucunun BFS'ten yazdığı `FlowFrom` ("A"/"B") attribute'undan.
- **Animasyonlar:**
  - yapı kurulma, kaldırma (kayıtlı tür, seviye ve konumdan kurulan geçici kopya), geliştirme;
  - boru döşeme;
  - `Shared/Util/BuildFx` (toz, eğriler).
  - Sunucu yeni modele `BornAt`, geliştirmede `UpgradedAt` yazar. Kayıt yüklemede yazılmaz, sonradan girende animasyon yok.
- **Ayar ve ses:**
  - `GameConfig.Visuals.Structures`.
  - `AudioConfig`: `StructureBuild`, `StructureRemove`, `PipeLay`. Mevcut sesler farklı perdede, geçici. Öneri: gerçek inşa sesi.
- **Teşhis:** `Map.Structures` / `Map.Pipes` üzerinde `Profile = true` olunca `Prof_Fx`, `Prof_FxBulk`, `Prof_Pipe`.
- **Ölçüm:** 20 Lv5 yapı ve 150 boruda ek ~0.3 ms/kare. Telefon G34'te.
- **Not:** Lobi Rojo'ya bağlanınca `src/shared`'deki yeni modüller (`BuildFx` vb.) oraya da gelir, zararsız.

### 5.5.34 Deve cilası (G38'de kuruldu)
- **Model:** `MountService` sunucuda kodla kurar, Studio nesnesi yok. 39 parça:
  - iki parçalı boyun, baş, göz, kulak;
  - dizli bacaklar, hörgüç, kuyruk;
  - kırmızı eyer örtüsü, şeritler ve püskül;
  - iki yanda deri su tulumu.
  Tulumlar ve turkuaz şerit binenin `Water / Capacity` oranıyla değişir. Hareketli parçalar oynatılabilir eklemle bağlı.
- **Hareket (`MountController`, istemci, herkeste):**
  - yürürken çapraz çiftli bacak ritmi ve diz bükümü, gövde, boyun, baş, hörgüç ve tulum sallanması;
  - dururken kuyruk, kulak ve nefes.
  - 25 stud içinde her kare, 150 stud'a kadar seyrek, ötesinde yok.
- **Oturma:**
  - `Humanoid.Sit` yok. `HipHeight` kalça eyere oturacak şekilde hesaplanır.
  - Bacak pozu istemcide eklem `Transform`'u her karede yazılarak yapılır (R15 eklemleri `AnimationConstraint` ya da Motor6D, ikisi de desteklenir). Animasyon asseti ya da IK yok.
  - İnince, ölünce ve yenilenince normale döner.
- **Birinci şahıs:** `Camera.MountOffset` (0, 0.9, 0.3). Boyun ve baş önde, nişangâh açık. G36 kolları ve kap doğru yerde.
- **Ayar:** `GameConfig.Visuals.Camel`. `MountsConfig` değişmedi.
- **Ölçüm:** 1 yürüyen ve 3 duran deveyle ~0.17 ms/kare. 4 deve yakında yürürse ~0.3 ms (tahmin).
- **Açık (G34):**
  - gerçek 2 istemciyle başkasının devesi ve pozu;
  - telefon ve gamepad;
  - devede gerçek su dökme;
  - gerçek satın alma ve binme tuşu.

### 5.5.35 Fırça izi yeşillenme (G39'da kuruldu)
- **Mantık:**
  - Bölge başına 40x40 = **1.600 hücre** (2 stud). Hücre ihtiyacı = hedef / 1.600. `Required` ve eşik aynı.
  - Ortak yardımcılar `ZonesConfig`'te.
  - `Shared/Util/CellCodec`, `TileCodec`'in yerine geldi (silindi).
- **Fırça:**
  - Nişan etrafında 6 stud.
  - Hücre seçimine çeyrek hücre pay eklendi. Pay olmadan köşede 4 stud'a küçülüyordu. Görünür çap 6–8 stud.
  - İki tik arasında nişan hareket ettiyse kapsül uygulanır, hızlı gezdirmede iz kopmaz.
  - G35b kuralları aynen geçerli: sığan kadar harcanır, kesir bölge başına birikir, nişan sunucuda doğrulanır.
  - Otomasyon (`AddAreaWater`) hücrelerle çalışır.
- **Kayıt:**
  - Çöl `Version 4`. Eski karo seviyeleri 4 hücreye taşınır, kayıpsız (kopyada doğrulandı, gerçek kayıt yedeklenip taşındı).
  - Gerçek kayıt 10.148 → 19.486 karakter. En kötü ~135 KB (sınırın %3'ü).
  - Eski veriden gelen izler 4 stud basamaklı görünür, yeni dökümler yuvarlak.
  - **Yayın notu:** yayından sonra Creator Hub'da **Shut down all servers** yapılır. Eski sürüm sunucusu v4 kaydı açarsa `Progress` kaybolmaz ama izin şekli bozulur.
- **Görünüş (`ZoneController`):** bölge başına opak MeshPart (`Ground_<Id>`). Low-poly yüzey EditableMesh'te UV ile kurulur, `CreateDataModelContentAsync` ile opak içeriğe çevrilir. Editable mesh sayısı bütçesi böylece aşılmaz, 60 bölgenin hepsi ayrı parça.
  - **Doku (EditableImage):** kısmi bölgeye kendi 160x160 dokusu (stud başına 2 piksel, ~100 KB). Bütçe dolarsa 40x40, o da olmazsa ortak doku ya da düz renk. Boş bölgeler ortak kum, tamamlanmışlar ortak çimen dokusu paylaşır. Ölçümde 60 bölgede 7–9 kendi doku vardı.
  - **Piksel rengi:** hücre doluluğu bilinear yumuşatılır, gürültü eklenir, yumuşak eşikle kum, ıslak kum ve çimen olur. Gürültü bölge boyunda periyodik, sınırda dikiş yok.
  - **Yazma sınırları (G18b):** bölge başına 0.1 sn'de bir, karede en çok 3 bölge ve 1.5 ms, yazım başına 2.048 piksel (`ZoneGround.Texture.*`).
  - `DryHint`, `PopFlash`, döküm dalgası (iz çizgisi boyunca) ve tamamlanma dalgası korundu.
  - Yedek yol: `MeshEnabled = false` ya da bütçe dolu olunca düz parça.
- **Detaylar:** çimen öbekleri hücre başına tohumlu, dolan hücrede büyür. Taş, dal ve kemik, durduğu noktanın doluluğu sıfırken görünür. Halka ve öbek taşması fırça boyuna göre küçüldü.
- **Ölçüm:**
  - istemci döküm sırasında ~0.04 ms/kare;
  - sunucu döküm medyanı 0.36 ms (en kötü 0.9 ms, hedef 0.5'in üstünde, izlenmeli);
  - ağ: döken oyuncu başına ~520 B/sn.
  - Tam hız için nişan ~16 stud/sn gezmeli, G35b ile aynı. Denge sayıları değişmedi.
- **Açık:**
  - telefonda doku belleği ve FPS (G34);
  - bazı açılarda bölge soluk görünüyor (malzeme yansıması);
  - tamamlanma dalgası sunucu testinde tetiklenmedi, kullanıcı Play'inde görülecek.

### 5.5.36 Görevler (G40'ta kuruldu)
- `Shared/Config/QuestsConfig`, `QuestService` (sunucu), `QuestController` (istemci). Yeni remote yok.
- **Hikaye:** 16 sıralı adım. Mevcut oyuncu zaten yaptığı adımları ödülsüz atlar (kullanıcının kaydı adım 10'dan başladı). Bir olayla birkaç adım art arda bitebilir.
- **Günlük:** her gün 3 görev, oyuncu ve gün bazında tohumlu seçilir, UTC gün dönünce yenilenir. Hedefler kaba ve ilerlemeye göre ölçeklenir (dökme: Spoon 20, Bucket 120, Tank Cart 370 su).
- "Bölgenin %X'i" görevi yerine iki görev var: "Help turn a zone green" ve "Pour water in different zones".
- **Ödül:** otomatik verilir, Claim düğmesi yok, iki kez verilmez. Hikaye toplamı 450 Leaves (ilerlemenin ~%3.4), günlüklerle ~%4.5.
- **Kayıt:** oyuncu kaydına `Quests = { Story = { Step, Count }, Daily = { Day, List } }` eklendi. `reconcile` ile, `Version` 1 kaldı. Gerçek kayıt yedeklendi ve doğrulandı.
- **G45 için:** günlük görev tanımında `Scope` alanı hazır.
- **Arayüz:**
  - sol kenarda görev kartı;
  - günlük panel: J, L1 ya da Daily düğmesi (Studio nesneleri: `StarterGui/Quests`, `InputContexts/Gameplay/Quests`);
  - kutlama: "Quest complete!", ses ve "+N";
  - hedef yönünde küçük yeşil elmas işaret (30 stud'dan yakında gizlenir).
- **Ölçüm:** sunucu döküm başına ~0.004 ms. Ağ, döken oyuncu başına en çok ~400 B/sn.
- **Açık (G34):** telefonda görev düğmelerine dokunma gerçek cihazda denenmeli (emülatörde tıklama çalışmadı).

### 5.5.37 Gün-gece ve yağmur (G41'de kuruldu)
- `WeatherService` (sunucu), `WeatherController` (istemci), `BoostService` (çarpanlar). Yeni remote yok, durum workspace attribute'larıyla gider.
- **Gün:**
  - 18 dk, sunucu saatinden hesaplanır, herkeste aynı.
  - Gece ışık, sis, renk ve bulutlar yumuşak geçer.
  - Gece vahada 6 fener ve kamp ateşi yanar. Ateş böcekleri vahada ve yakındaki tamamlanmış bölgelerde çıkar.
  - Gece yeşil, kum, `DryHint` ve ıslak kenar ayırt edilir.
  - Dokunmatikte parçacık ve ışık azalır.
- **Yağmur:**
  - Nadir, rastgele sunucu olayı. 20 sn uyarı ("Rain is coming!"), sonra 2–3 dk yağmur.
  - Kap kapasitesi ve Leaves 2x. Görev ödülleri ve iadeler 1x.
  - Bölgeler kendiliğinden yeşillenmez. Yağmur bitince kapta kalan fazla su korunur.
  - HUD rozeti: `StarterGui/HUD/LeavesCounter/RainBadge` (Studio nesnesi).
  - Ses `AudioConfig.Sounds.Rain` (Creator Store 6657181480, düzeyi kulakla ayarlanmalı).
- **`BoostService` (G46 buraya eklenir):** kaynaklar birbiriyle çarpılır. Kapasite çarpımının üst sınırı 16, Carry geliştirmesi bu sınırın dışında. Leaves çarpanı `AwardLeaves`'te LeafBonus ile çarpılır.
- **Test kancası:** `GameConfig.Debug.Enabled` (yayında `false`). Açıkken workspace `DebugHour` ve `DebugRain` attribute'ları saati ve yağmuru tetikler.
- **Ölçüm:** Studio'da gündüz, gece ve yağmur farkı ölçülemeyecek kadar küçük (16.7 ms, 60 fps sınırı). Telefon G34'te.

### 5.5.38 Kum fırtınası (G42'de kuruldu)
- **Olay:** `WeatherService` içinde sunucu olayı. 35–60 dk arayla gelir: 20 sn uyarı ("Sandstorm is coming!"), sonra 60–90 sn fırtına. Yağmurla çakışırsa ertelenir. İstemci başlatamaz.
- **Etki:**
  - kum renginde sis, kum taneleri ve toz bulutu (dokunmatikte az);
  - rüzgâr uğultusu;
  - `WindController` ile bitki ve yakın öbekler sertçe sallanır;
  - HUD'da `StormBadge` (Studio nesnesi, şimdilik yağmur rozetiyle aynı mavi stil).
  - Oyuncu %15 yavaşlar. `BoostService` üzerinden, binekte de aynı oran.
- **Aşınma (`ZoneService:ErodeEdges`):**
  - fırtına başında bitmemiş ve ilerlemesi olan bölgelerin payı belirlenir: en çok `Progress`'in %4'ü ya da 5 su, hangisi küçükse;
  - 3 sn'de bir küçük tam sayı adımlarla, sadece kuru kumla komşu kenar hücrelerden alınır;
  - `Progress` = hücre toplamı, kesir korunur, kayıt aynı yoldan;
  - tamamlanmış bölgeye ve Leaves'e dokunulmaz;
  - yakında kısa kum savrulması.
- **Ölçüm:** aşınma adımı bölge başına ~0.4 ms, 9 bölgede en kötü 4.5 ms (3 sn'de bir). Ağ, fırtınada ~5.7 KB/s.
- **Denge:** 1–2 bölge açıkken fırtına başına ~2–4.5 su. 3 saat hedefine < 1 dk ekler (9 bölge açıkken 1–2 dk). Sayılar değişmedi.
- **Açık:**
  - geç giren oyuncu ve telefon (G34);
  - kum taneleri az görünürse Config'ten artırılır;
  - rozet kum rengi istenebilir.
  - DataStore'da yedek anahtarı `DesertBackup_G42/desert_<userId>` duruyor (silinebilir).

### 5.5.39 Hayvanlar (G43'te kuruldu)
- `AnimalController` (istemci), `GameConfig.Animals`. Yeni remote, fizik ve Humanoid yok. `WeatherController` `NightLevel` ve `RainLevel`'i dışarı açar.
- **Modeller:** koddan kurulan düz renkli low-poly modeller. Tavşan 7 parça, ceylan 15, kuş 6, kelebek 3.
- **Davranış:**
  - kuşlar bölge üstünde daire çizer, ara sıra ağaca konar;
  - kelebekler çiçekler arasında dolaşır;
  - tavşan ve ceylan oyuncudan kaçar.
  - Ceylan halka 3'ten itibaren. Bölge başına sayılar halkaya göre Config'te.
- **Geliş:** canlı tamamlanmada hayvanlar kenardan girer, kuşlar yüksekten gelir. Kayıttan yüklenen bölgede hazır. Bölge sınırında kalır (60 bölgede ~4.700 örnekte taşma yok).
- **Hava:**
  - gece kelebek yok, kuşlar ağaçta;
  - yağmurda kuşlar sığınır;
  - fırtınada kuş ve kelebek gizlenir, yerdekiler çömelir.
- **Performans:**
  - yakında canlı, 900 stud'da 0;
  - masaüstünde 32 hayvanla 0.25–0.29 ms, en kötü ~0.44 ms;
  - dokunmatik yolunda 14 hayvan;
  - maliyet 0.4 ms'yi aşınca güncelleme aralığı kendiliğinden uzar.
- **Açık (G34):** gerçek telefon, iki istemci, bineğin üstünde kaçma.
- **Bulunan hata (G44'e eklendi):** canlı tamamlanmada `growPlants` bitkiyi iki yoldan büyütüyor olabilir (Zone 13'te 10 ağaçtan 8'i ~1 stud kaldı).

### 5.5.40 Hortum ve su kulesi (G44'te kuruldu)
- **Hortum:**
  - **Dosyalar:** `HoseConfig`, `HoseModels`, `HoseController`, `WaterService` (sunucu tarafı).
  - **Studio nesneleri:** `Remotes.BuyHose` (RemoteFunction), `Remotes.HoseRequest` (RemoteEvent), `InputContexts/Gameplay/Hose` (H, D-pad yukarı, dokunmatik `StarterGui.HoseButton`).
  - **Satın alma:** mağaza Upgrades sekmesinde "Hose" kartı, 5 seviye. Fiyat 300 / 450 / 675 / 1.012 / 1.518.
  - **Takma:** vahada ya da bağlı kanalda. Kuleye takılmaz. Kanal kaybolursa hortum düşer.
  - **Dökme:** G35b/G39 kuralları aynen, kap suyu harcanmaz. Akış Seviye 1'de 1.5, Seviye 5'te 2.7 su/sn. `BoostService` kapasite çarpanından etkilenmez, Leaves çarpanı her zamanki gibi.
  - **Uzunluk:** oyuncu `Length + 2` stud'dan uzaklaşınca sunucu hortumu çıkarır ("snapped back"). %85'ten sonra hortum kırmızılaşır.
  - **Görünüş:** hortum başına 12 parça, `BulkMoveTo`. 50 stud ötesinde 4 karede bir, 150 stud ötesinde gizli.
  - **Kayıt:** oyuncu kaydına `reconcile` ile eklendi.
- **Su kulesi (`Structures/WaterTower`):**
  - 5 seviye, en çok 4 kule, `BaseCost` 600.
  - Borudan dolar (40–150 su). Yanında kap ~1.9 su/sn dolar, kule aynı hızda azalır.
  - Durumlar: "Filling", "Full", "Empty", "Not connected".
  - Su `desert.Structures[Id].Water`'da, çöl `Version` artmadı.
- **Hikaye:** zincir 16 → 19 adım.
  - Yeni adımlar: 12 "Buy a hose and attach it at the oasis", 14 "Place a water tower", 19 "See the desert come alive" (5 halkadan birer bitmiş bölgeyi gezme turu).
  - Taşıma: `Story.Ver = 2` ve `Replay` alanı. Yeni adımın gerisindeki oyuncu o adıma döner, eski adımları ödülsüz yeniden geçer.
- **Bitki hatası düzeldi:** canlı tamamlanmada bitki `ChildAdded` ve `Completed` yollarından iki kez büyütülüyordu. Şimdi her bitki bir kez büyür.
- **Denge:**
  - Hortum kanallı bölgeleri ~2 kat hızlandırır.
  - Oyun süresi tahmini ~170–180 dk → ~145–160 dk.
  - Öneri: hortum `BasePrice` 400, `PriceGrowth` 1.6 (400 / 640 / 1.024 / 1.638 / 2.621) ya da Seviye 5 hızı 2.4. Kule `BaseCost` 400.
  - **Kullanıcı kararı (11.8):** hortum pahalılaşmıyor, oyun yeni bölgelerle uzuyor (G44b).
- **Açık:**
  - `Replay` sırasında görev kartı verilmeyecek ödülü gösteriyor;
  - hortum takılıyken alt panel hâlâ kabı gösteriyor;
  - kanal boru ucuna yakın konunca boru çekmeden bağlı sayılıyor (G20'den gelen kural);
  - iki oyunculu hortum görünüşü test edilmedi (G34).

### 5.5.41 Halka 6–7 (G44b'de kuruldu)
- **Bölgeler:** **112 bölge**: halka 6 = Zone 61–84, halka 7 = Zone 85–112. `ZonesConfig` bölgeleri kuralla üretir (halka 2–5'i de birebir verir, eski Id'ler aynı).
  - `ZonesConfig.RingRequired`: halka 1–5 150, halka 6 200, halka 7 250. Bonus `CompletionBonusRatio` ile (80, 100).
- **Studio nesneleri:**
  - `Zone_61..112` (Zone_60 kopyası);
  - `Ground/Sand` 1400×1400;
  - `Ground/Dunes` en çok 132 stud, `Map/Scenery` 19 tepe en çok 159 stud dışarı itildi.
- **Kayıt:** `reconcile` ile 112 bölge, çöl `Version` 4 kaldı. En kötü ~255–260 KB (sınırın ~%6'sı).
- **Bağlı sistemler:**
  - `PlantSets[6]`, `[7]`; hayvanlar yeni halkalarda.
  - Otomasyon tüm yeni bölgelerde çalışır. Halka 7 merkezine 17 boru parçası (1.080 Leaves), `MaxPipes` 150 yeterli.
  - Görevler: "Green the whole desert" 112 bölge, tur 7 halka, zincire halka 6 ve 7 adımları. Zincir `Story.Ver = 3`.
  - `Story.ReplaySkip`: ödülü alınmış adımlar. G44 kuralının ikinci taşımada ödülü iki kez verme açığını kapatır.
  - Fırtına aşınması karelere bölündü (`ZonesPerFrame = 8`), en kötü kare 11 → 2.3 ms.
- **Hortum UI:** `Replay`'de görev kartı ödül göstermez, hortum takılıyken alt panelde "Hose" yazar.
- **Ölçüm:**
  - istemci kodu ~1.1 ms/kare (telefon görünümü 1.5 ms);
  - girişte bölge verisi ~19.5 KB (en kötü ~250 KB);
  - pasif gelir oyun sonunda 2.24 Leaves/sn.
- **Denge (hesap, ölçüm değil):** yeni halkalar ~100–115 dk ekler, toplam ~4.1–4.6 saat. Halka 7 uzun gelirse yayından **önce** `RingRequired[7]` 225'e indirilebilir (sonra düşürmek istenmiyor).
- **Açık (G34):** gerçek telefonda FPS. Studio'da kare 19–25 ms dalgalanıyor, ölçüme göre yük Studio'dan geliyor.

### 5.5.42 Ortak görevler (G45'te kuruldu)
- **Tanım:** `QuestsConfig`'te 4 görev, `Scope = "Server"`: "Pour water together", "Green zones together", "Fill containers together", "Earn Leaves together".
- **Seçim ve kayıt:** çölde günde 1 tane. Durum çöl kaydında (`desert.SharedQuest`), `reconcile` ile, `Version` 4 kaldı. Seçim host ve gün tohumlu.
- **Hedef:** tek kişilik günlük hedef × 2 × (1 + 0.6 × (oyuncu − 1)).
  - Oyuncu sayısı görev kurulurken sabitlenir. Görev ilk oyuncu hazır olduktan 12 sn sonra kurulur, böylece lobiden sırayla gelenler sayılır.
  - Sayı `SessionService:GetInvitedCount`'tan gelir.
- **Ödül:** bitince o an çöldeki herkese verilir: tek kişilik günlüğün 1.5 katı, çarpansız.
  - Oyuncu başına günde bir: oyuncu kaydında `Quests.SharedClaimDay`. Farklı arkadaşların çöllerinde art arda alınamaz. Misafirin kaydına sadece ödül ve gün işareti yazılır.
  - Katkısı olan ve aynı gün çöle dönen oyuncu ödülünü sonradan alır. Katkısız geç gelen almaz.
- **Salt okunur çöl:** ortak görev tamamen kapalı (ödül tekrarını önler).
- **Arayüz:** günlük panelde "Together" satırı (çubuk, `X / Y`, oyuncu sayısı), "Team quest complete!" kutlaması. Yeni remote ve yeni Studio nesnesi yok.
- **Test:** tek oyuncu ve Server & 2 Clients geçti. Studio test oyuncuları (negatif Id) gerçek kayda yazmıyor. Depoda zararsız `player_-1`, `player_-2`, `desert_-1` anahtarları kaldı.
- **Açık (G34):** telefonda dokunma.

### 5.5.43 Robux paketleri (G46'da kuruldu)
- **Dosyalar ve Studio nesneleri:**
  - `MonetizationConfig` (Id'ler henüz 0), `MonetizationService`, `BoostService`'te `"GamePass"` kaynağı.
  - `Remotes.BuyPass` (RemoteFunction), `Shop.Root.Tabs.Tab_Boosts` (dört sekme genişliği 0.235), `Shop.PassTemplate`, `HUD.LeavesCounter.PassBadge` (Studio nesneleri).
- **Pass'ler:** Leaf Boost 2x, Big Leaf Boost 4x, Mega Leaf Boost 8x. Leaves ve kap kapasitesi o kadar artar.
  - Id 0 iken "Coming soon", alınamaz ve etkisizdir.
- **Sahiplik:** girişte `UserOwnsGamePassAsync`. Hata olursa birkaç kez yeniden dener, sonra 5 dk'da bir bakar. Oyun içi alım anında açılır.
- **Çarpan ve sıra:**
  - Sadece en yüksek pass geçerli.
  - Sıra sadece bizim mağazada zorlanır. Roblox pass'leri gizlemeye izin vermiyor, web'den ya da Roblox Shop'tan sırasız alınırsa en yüksek geçerli olur.
- **Çarpanın kapsamı:**
  - Pasif gelir ve otomasyon Leaves'i de çarpılır (yağmur kuralı).
  - Görev ödülleri, iadeler ve hortum akışı çarpansız.
  - 8x + yağmur = 16 (kapasite sınırı).
- **Arayüz:**
  - mağazada "Boosts" sekmesi: Owned / Buy / Requires, Robux fiyatı ayrı etikette;
  - HUD'da yeşil "Boost Nx" rozeti.
- **Hile:** sırası gelmeyen pass için pencere açılmaz, hatalı girdi ve spam reddedilir. İstemcinin yazdığı `PassTier` sunucu çarpanını değiştirmez.
- **Denge (hesap):** toplam süre pass'siz ~4.1–4.6 sa, 2x ~3.3–3.8, 4x ~2.6–3.1, 8x ~2.0–2.6.
  - 8x'te mağaza ilk ~20–30 dk'da önemsizleşir. `MaxCapacityBoost` 16 yeterli.
  - Seçenek (kullanıcı kararı): pass Leaves çarpanı kapasiteden ayrılabilir (ör. 8x kapasite, 4x Leaves).
- **Kullanıcıya kalan:**
  - Creator Hub > Monetization > Passes'ta üç pass'i oluşturmak (isim, açıklama, görsel ve adımlar `RAPORLAR/G46.md` bölüm 3'te);
  - fiyatlar 3 ya da 5, 10, 50 Robux;
  - Id'leri vermek. Id'ler `MonetizationConfig`'e yazılır, sonra Studio'da test satın alması (taklit, Robux harcanmaz) ve yayın.

### 5.5.44 Dron (G47'de kuruldu)
- **Kod:** `DroneConfig`, `DroneService`, `DroneController`, `DroneFxController`. `ZoneService`'te blok API'leri: `FindDryBlock`, `AddBlockWater`, `GetBlockCenter`. Kodun çoğunu Gemini Neon yazdı, Claude uyguladı ve test etti.
- **Studio nesneleri:** `Remotes.BuyDrone`, `Remotes.DroneAction`, `InputContexts/Gameplay/Drone` (G, D-pad sol), `StarterGui.DroneButton`.
- **Satın alma ve seviye:**
  - En çok 3 dron: 600 / 1.800 / 5.400 Leaves.
  - 5 seviye: Tank 30 → 135, Rate 0.6 → 2.0 su/sn, Speed 16 → 32.
  - Yükseltme tankı doldurmaz, yeni kapasite bir sonraki dolumda gelir.
  - Kayıt: oyuncu kaydında `Drones`, `reconcile` ile.
- **Gönderme:** sunucu bölgeyi oyuncunun durduğu yerden bulur, istemcinin yolladığı numarayı yok sayar. Geri çağırma var.
- **Sulama ve depo:**
  - Kuru 2x2 blokları sırayla sular, kesir ve `Progress` tutarlı.
  - Tank bitince dolum için kaynağa gider ve döner.
  - Bölge bitince eve döner ve kayıttaki bölgeyi sıfırlar.
- **Hava:** fırtınada barınakta bekler, yağmurda dolum hızlı (4 → 2.2 sn).
- **Ölçüm:** halka 3 bölgesi, tek dron: Seviye 1 8.7 dk, 2 5.5, 3 4.5, 4 3.9, 5 2.5 dk.
- **Açık:**
  - halka 5/7 süreleri ve pompa/hortumla karşılaştırma;
  - kayıttan yükleme (girişte dron kaldığı yerden devam ediyor mu);
  - 3 dron + 20 kaynak performansı;
  - gamepad odağı;
  - "Send a drone" hikaye adımı.

### 5.5.45 Günlük giriş ödülü ve Rebirth tanıtımı (G48'de kuruldu)
- **Kod:** `DailyLoginService` (sunucu), `DailyLoginController` (istemci). Yeni remote yok, Studio nesnesi yok.
- **Ödüller:** `GameConfig.DailyLogin`: 50, 75, 100, 150, 200, 300, 500 Leaves, çarpansız, otomatik (Claim yok).
- **Seri:** bozulmaz, 7'den sonra Day 1. Oyun açıkken gün dönerse 15 sn'lik kontrolle tek ödül.
- **Kayıt:** `Login = { Day, LastClaimDay }`, `reconcile` ile, oyuncu `Version` 1.
- **G49 kancası:** 7. gün için `BonusSkin = nil` ve `Claimed` sinyali.
- **Rebirth:** mağazada Boosts sekmesinin sonunda kilitli "Rebirth: Coming soon" kartı. Hikaye zinciri bitince "Rebirth is coming soon!" bildirimi. Rebirth mantığı ve kaydı yok.
- **Açık (G34):** dar dikey telefonda gösterge `LeavesCounter` ile çakışabilir. Gamepad ile kapatma.

### 5.5.46 Kap ve deve görünümleri (G49'da kuruldu)
- **Kod:** `SkinsConfig`, `SkinService` (sunucu). Kap görünümü istemcide (`HeldItemController`), deve renkleri sunucuda (`MountService`). Değişince model yeniden kurulmaz, renkler yerinde güncellenir.
- **Studio nesneleri:** `Remotes.SkinAction` (RemoteFunction), `Shop.Root.Tabs.Tab_Looks`. Beş sekmenin genişliği 0.185.
- **Görünümler (her türde "Classic" varsayılan, Robux yok):**
  - Kap, Leaves ile: Clay 600, Ocean 900, Desert Rose 1.500, Neon Green 2.500.
  - Deve, Leaves ile: Nomad 1.200, Festival 3.000.
  - Ödüller: Golden (7. gün girişi), Frost (halka 3), Royal (deve, halka 5), Night (deve, hikaye sonu).
- **Kayıt:** `Skins = { Owned, Container, Camel }`, `reconcile` ile. Boş kuşanma `''`.
- **Doğrulama:** satın alma mağaza kilidiyle, kuşanma kendi sıklık sınırıyla. Sahiplik, fiyat, tür ve girdi tipi sunucuda. Açılınca "New look unlocked!".
- **Sapmalar:**
  - Halka ödülleri geriye dönük verilmez, sadece hikaye sonu geriye dönük.
  - Deve süsü yapılmadı. Örtü, şerit, püskül ve eyer renkleri değişir.
- **Açık (G34):** Server & 2 Clients ile ikinci gerçek istemci, telefon boyutu, gamepad odağı.

### 5.6 Yayın sonrası kontrol listesi (kullanıcı + G07)
- [x] Lobi yeni deneyim olarak (başlangıç place'i), çöl aynı deneyime ikinci place olarak yayınlandı. `LobbyConfig.DesertPlaceId` / `LobbyPlaceId` dolduruldu, iki place yeniden yayınlandı (G31)
- [x] Game Settings > Security > Enable Studio Access to API Services
- [x] (G31) Kalıcılık testi: bakiye, geliştirme seviyeleri, `LeafFraction` ve çöldeki yapılar oyundan çıkıp girince geri geliyor mu (G02 test 5, G11, G17)
- [~] Kilit testi: iki sunucuda aynı oyuncu ve aynı çöl (G31: tek cihazla hızlı çık-gir geçti, iki cihaz G34)
- [x] **Enable Mesh / Image APIs** açık (Creator Dashboard > Configure > Settings veya Studio > Experience Settings > Security). Kapalıysa herkes düz yedek zemini görür (G15).
- [x] Creator Hub'da otomatik veri silme (RTBF) anahtar şablonları: `PlayerData_v1/global/player_{UserId}`, `DesertData_v1/global/desert_{UserId}` (G31)

## 6. Kilometre taşları
- **M1 — Oynanabilir çekirdek:** harita iskeleti, vaha, 3 bölge, doldur/dök, Yaprak, 3 kap, mağaza, kayıt.
- **M2 — İlerleme:** Rojo, elmas harita (halka 1-2, 12 bitişik bölge), döküldüğü yerde yeşillenme, 8 kap, karakter geliştirmeleri, yeşillenme efektleri, bitkiler. Hedef: 12 bölge ~1.5 saat.
- **M3 — Otomasyon:** tek parça low-poly zemin, halka 3 (12 bölge), yapı altyapısı, pompa, fıskiye, deve taşıyıcı, kanal, pasif gelir, Tank Cart. Çevrimdışı kazanç yok. Hedef: M3 aktif oyun ~2 saat.
- **M4 — Lobi ve cila:** lobi place'i, parti pedleri, teleport, ses, parçacıklar, UI cilası, Party API.
- **M5 — Rebirth** ve sonraki çöller. Sonra gelir modeli. **(2026-12-12 güncellemesi: M5 "Yaşayan çöl" oldu, bkz. 11. Rebirth ve yeni çöller şimdilik yok.)**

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
| G08 | Rojo kurulumu: script'ler repo'da `.luau` dosyası | Opus 5.5 | ✅ bitti |
| G09 | Elmas harita: 12 bitişik bölge, ince karolar, kilitlerin kaldırılması | Sonnet 5.5 | ✅ bitti |
| G10 | Döküldüğü yerde yeşillenme: karo bazlı su, %90 tamamlanma, kayıt | Opus 5.5 | ✅ bitti |
| G11 | 8 kap + karakter geliştirmeleri (mağazaya sekme) | Sonnet 5.5 | ✅ bitti |
| G12 | Yeşillenme efektleri, karo kenarlarını kıran çimen öbekleri, halkaya göre bitki çeşitliliği | Sonnet 5.5 | ✅ bitti |
| G13 | M2 denge (1.5 saat hedefi) ve test turu | Opus 5.5 | ✅ bitti |
| G14 | Döküm yarıçapı: su sadece döküm noktası çevresine gider | Sonnet 5.5 | ✅ bitti |
| **M3** | | | |
| G15 | Bölge zemini tek parça low-poly yüzey (EditableMesh), sunucu karo parçalarından bağımsız | Opus 5.5 | ✅ bitti |
| G16 | Halka 3 haritası (12 bölge), `PlantSets[3]`, geçici `Required` | Sonnet 5.5 | ✅ bitti |
| G17 | Yapı altyapısı: `StructuresConfig`, `StructureService`, yuvalar, kurma/yükseltme, kayıt, otomasyon suyu yolu | Opus 5.5 | ✅ bitti |
| G18 | Pompa ve fıskiye | Sonnet 5.5 | ✅ bitti |
| G18b | Otomasyon suyunun istemci performansı (seyrek yayın, ucuz refresh) | Opus 5.5 | ✅ bitti |
| G19 | Serbest yerleştirme: yapılar mağazadan alınır, istenen yere konur; yuvalar kalkar; pompa/fıskiye dairesini sular | Opus 5.5 | ✅ bitti |
| G20 | Boru: oyuncu vahadan boru döşer, pompa, fıskiye ve kanal boruya bağlıyken çalışır | Opus 5.5 | ✅ bitti |
| G21 | Kanal (boruya bağlı dolum havuzu) ve deve binek (hız) | Sonnet 5.5 | ✅ bitti |
| G22 | Pasif gelir ve M3 test turu (denge yok) | Sonnet 5.5 | ✅ bitti |
| G23 | Halka 4–5 haritası (36 bölge, toplam 60), harita genişletme, çok bölgede istemci performansı | Sonnet 5.5 | ✅ bitti |
| G23b | Hata: çimen çıkıyor ama zemin yeşile dönmüyor / geç dönüyor (9.8) | Opus 5.5 | ✅ bitti |
| G24 | Denge (9.7): bütün bölgeler 150 su, kap kapasiteleri, bütün fiyatlar ve sayılar (kodda "GEÇİCİ, G22" yazan her şey), ~2 saat | Opus 5.5 | ✅ bitti |
| **M4** | (bölüm 10) | | |
| G25 | Sadece kuru yer ıslanır + kalan kuru yer ipucu (fıskiye köşeleri) | Opus 5.5 | ✅ bitti |
| G26 | Tabela ve UI cilası (tabela çakışması, mağaza/HUD, telefon düzeni, kanal kartı) | Sonnet 5.5 | ✅ bitti (gerçek telefon/gamepad G31'de) |
| G27 | Temel ses seti (Audio API) ve parçacık cilası | Sonnet 5.5 | ✅ bitti |
| G28 | Birinci şahıs kamera (yerleştirmede kuşbakışı), 8 kabın elde modeli, deve üstünde birinci şahıs (10.3) | Opus 5.5 | ✅ bitti |
| G29 | Su görselleri: dökerken akan su, canlı vaha suyu, fıskiye/pompa suyu (10.3) | Sonnet 5.5 | ✅ bitti |
| G30 | Lobi place'i: parti pedleri, reserved server ışınlama, host verisi, Party | Opus 5.5 | ✅ bitti (yayın testi G31'de) |
| G31 | Yayın hazırlığı ve M4 test turu (5.6 listesi, arkadaşlarla test) | Sonnet 5.5 + kullanıcı | ✅ bitti (özel yayın + tek kişilik test; kalanlar G34) |
| G32 | Kontroller: Tab ile mağaza, imleç yerine sadece nokta, sol tık basılı tuttukça yavaş dökme (10.5) | Opus 5.5 | ✅ bitti |
| G33 | Grafik cilası: ışık ve atmosfer, uzak manzara, yeşillik zenginliği, kum detayı (10.5) | Sonnet 5.5 | ✅ bitti (kullanıcının görsel onayı ve yayın bekliyor) |
| G39 | Fırça izi yeşillenme: kare yerine akışın yolunda ~6 stud yuvarlak, doğal kenarlı iz; öbek ve taşlar ize uyar (10.8) | Opus 5.5 | ✅ bitti (kullanıcı onayladı, kayıt v4) |
| G40 | Görevler: hikaye/ilerleme görevleri + günlük görevler (11.2) | Opus 5.5 | ✅ bitti (kullanıcı onayladı) |
| G41 | Gün-gece döngüsü ve yağmur olayı (yağmurda 2x kap kapasitesi ve 2x Leaves) (11.3) | Sonnet 5.5 | ✅ bitti (kullanıcı onayladı) |
| G42 | Kum fırtınası: görüş, rüzgâr, bitmemiş bölgelerde yeşili biraz geri alır (11.3) | Opus 5.5 | ✅ bitti (kullanıcı onayladı) |
| G43 | Hayvanlar: bölge bittikçe gelen kuşlar, kelebekler, tavşanlar, ceylanlar (11.4) | Sonnet 5.5 | ✅ bitti (kullanıcı onayladı) |
| G44 | Hortum (kanala bağlı, sınırlı uzunluk) ve su kulesi (borudan dolan sınırlı depo) (11.5); ek: bitki büyütme hatası, hikaye son adımı | Opus 5.5 | ✅ bitti (kullanıcı onayladı; fiyat önerisi kararda) |
| G44b | Halka 6–7: 52 yeni bölge (60 → 112), harita büyür; hortum ve kule UI düzeltmeleri (11.8) | Opus 5.5 | ✅ bitti (kullanıcı onayladı) |
| G45 | Ortak görevler: günlük görevlerin bir kısmı çöldeki herkesin toplamıyla ilerler (11.6) | Sonnet 5.5 | ✅ bitti (kullanıcı onayladı) |
| G46 | Robux: 2x / 4x / 8x Leaves ve kap kapasitesi game pass'leri (11.7) | Opus 5.5 | ✅ bitti (kullanıcı onayladı; pass Id'leri bekliyor) |
| G47 | Dron: bölgeye gönderilen, kendi deposuyla 2x2 alan alan yukarıdan sulayan otomasyon (11.9) | Gemini `gemini-4-neon-high` (kod) + Sonnet 5.5 (uygulama, test) | ✅ bitti (kullanıcı onayladı) |
| G48 | Günlük giriş ödülü (bozulmayan 7 günlük seri) + Rebirth "Coming soon" tanıtımı (11.9) | Gemini `gemini-4-neon-medium` (kod) + Sonnet 5.5 (uygulama, test) | ✅ bitti (kullanıcı onayladı) |
| G49 | Kap ve deve görünümleri (Leaves ve ödüllerle açılır) (11.9) | Gemini `gemini-4-neon-medium` (kod) + Sonnet 5.5 (uygulama, test) | ✅ bitti (kullanıcı onayladı) |
| G34 | Herkese açmadan önce: mağaza görselleri ve yaş/içerik anketi, arkadaşlarla test, telefon ve gamepad, herkese açma (10.4) | Sonnet 5.5 + kullanıcı | bekliyor (kullanıcıya bağlı; cila turu bitti) |
| G35 | Kap cilası: detaylı modeller, içte su seviyesi, yürürken sallanma, vahada daldırma, canlı dökme, damla, yeni kap parlaması (10.6) | Sonnet 5.5 | ✅ bitti (kullanıcı onayladı) |
| G35b | Nişanlı dökme: su nişangâhın baktığı 8x8 stud lekeye düşer, yana yayılmaz, saniyede 3 su, yeşil yerde su harcanmaz (10.7) | Opus 5.5 | ✅ bitti (kullanıcı onayladı) |
| G36 | Eller: birinci şahısta ve herkeste avatarın kendi kolları kabı tutar (IK) (10.6) | Opus 5.5 | ✅ bitti (kullanıcı onayladı) |
| G37 | Yapı cilası: çalışırken hareket, seviyeye göre model, borularda akış, kurulma animasyonu (10.6) | Sonnet 5.5 | ✅ bitti (kullanıcı onayladı) |
| G38 | Deve cilası: yürüme animasyonu, oturma pozu, detaylı model, birinci şahısta deve başı (10.6) | Sonnet 5.5 | ✅ bitti (kullanıcı onayladı) |

Görev dosyaları sırayla, bir önceki görevin raporu işlendikten sonra yazılır.

**M1 durumu: ✅ tamamlandı** (2026-12-10). Kullanıcının yapacağı açık işler:
- [ ] Yayınlama ve 5.6'daki yayın testleri (Enable Mesh / Image APIs dahil)
- [ ] 2 oyunculu test: Studio'da **Test** sekmesi > **Clients and Servers** > oyuncu sayısı 2 > **Start** (MCP araçları bunu başlatamıyor). Kontrol: ortak ilerleme, bonusun ikisine de gelmesi, sonradan girenin yeşil karoları görmesi.
- [ ] (G13) Efektlere gözle bak: sıçrama, ıslak disk, çimen öbekleri, tamamlanma kutlaması (MCP ekran görüntüsünde 3D sahne siyah çıktı)
- [ ] Gerçek telefonda deneme: Pour butonunu basılı tutma, mağaza (G11'den Upgrades sekmesi, `"10 / 10"` gibi küçük etiketler) ve (G09'dan) 4.800 karolu haritada FPS
- [ ] (G10) 2 oyunculu testte ayrıca: iki oyuncu aynı bölgenin farklı yerlerine döküyor, ikisi de iki lekeyi görüyor

## 11. M5 planı: yaşayan çöl (2026-12-12)
### 11.1 Kullanıcı kararları ve sıra
- **Oyun sonu:** 60 bölge bitince oyun bitmez, çöl yaşar. Hayvanlar bölge bittikçe gelir. Rebirth ve yeni çöller şimdilik yok (4.5 eski fikir).
- **Sıra:**
  1. G40 görevler
  2. G41 gün-gece + yağmur
  3. G42 kum fırtınası
  4. G43 hayvanlar
  5. G44 hortum + su kulesi
  6. G45 ortak görevler
  7. G46 Robux paketleri
  8. G34 herkese açmadan önce
- **Genel kurallar:**
  - Sunucu otoriter.
  - Yeni sayılar Config'te.
  - Oyuncunun gördüğü metinler İngilizce.
  - Her yeni sistem telefonda hafif kalır.
  - Kayıt biçimi değişirse kayıpsız taşıma (G39'daki gibi: yedek, kopyada doğrulama).

### 11.2 Görevler (G40)
- **Hikaye/ilerleme görevleri:** baştan sona yol gösteren, sıralı, tek seferlik görevler. Örnek: "Fill your spoon at the oasis", "Buy a bucket", "Complete Zone 4", "Place your first sprinkler", "Connect a pipe".
  - Ekranda her an bir aktif görev görünür.
  - Ödül Leaves (ve gerekirse sonraki adımı gösteren ipucu ya da ok).
- **Günlük görevler:** her gün 3 görev (havuzdan seçilir), bitirince Leaves.
  - Gün sınırı UTC gece yarısı ya da rehberdeki öneri.
  - Kayıtta tutulur, sıfırlama sunucuda olur.
- Görev ilerlemesi sunucuda mevcut olaylardan sayılır: döküm, satın alma, yapı, tamamlanma. İstemci ilerleme yazamaz.
- G45 günlük görevlere "ortak" türü ekleyecek. Tasarım buna açık olsun.

### 11.3 Hava (G41, G42)
- **Gün-gece:** ~15–20 dk'lık gün (Config). Gece yıldızlar, vahada fenerler ve ateş böcekleri. Sadece görsel, oynanışa etkisi yok. G33 ışık ayarları gündüz ve gece arasında yumuşak geçer.
- **Yağmur (G41):**
  - Nadir sunucu olayı (Config: sıklık, süre ~2–3 dk).
  - Yağmur süresince herkesin **kap kapasitesi 2x** ve **Leaves kazancı 2x**.
  - Bütün bölgeler kendiliğinden **yeşillenmez** (kullanıcı kararı).
  - Görsel: yağmur, bulut, ıslak ışık. Ses. HUD'da "Rain! 2x" göstergesi.
- **Kum fırtınası (G42):**
  - Nadir olay: görüş azalır, kum uçuşur, rüzgâr sesi, oyuncu hafif yavaşlar.
  - **Bitmemiş bölgelerde yeşili biraz geri alır** (kullanıcı kararı). Kuru kumla komşu kenar hücreleri biraz azalır.
  - Tamamlanmış bölgeye dokunulmaz.
  - Kayıp sınırlı olmalı (Config: fırtına başına bölgenin en çok %X'i).
  - Leaves geri alınmaz. `Progress` hücrelerle tutarlı azalır.
  - Can sıkmayacak kadar hafif. Denge etkisi ölçülür.

### 11.4 Hayvanlar (G43)
- Bölge bittikçe o bölgeye birkaç hayvan gelir: kuşlar, kelebekler, tavşanlar, ceylanlar (halkaya göre çeşit).
- Hepsi istemcide, low-poly, basit gezinme ya da uçuş. Yakında canlı, uzakta yok (performans).
- Oyun sonunda (60 bölge) bütün çöl canlı.

### 11.5 Hortum ve su kulesi (G44)
- **Hortum:**
  - Vahaya ya da bağlı bir kanala takılır, ~30–40 stud uzanır.
  - Hortum elindeyken kap gerekmez, nişanlı dökme sürekli akar (G35b/G39 kuralları).
  - Uzunluğun ötesine gidilemez ya da hortum bırakılır.
  - Hortum seviyesi uzunluk ve hızı artırır. Fiyat ve sayılar Config'te, denge ölçülür.
- **Su kulesi:**
  - Yeni yapı. Yere konur, borudan vahaya bağlanınca yavaşça dolar (sınırlı kapasite).
  - Oyuncu kabını oradan doldurur. Boşalan kule tekrar dolmayı bekler.
  - Uzak bölgelere yürüme derdini çözer.

### 11.6 Ortak görevler (G45)
- Günlük görevlerin bir kısmı çöldeki herkesin toplamıyla ilerler ("Pour 2,000 water together"). Bitince çöldeki herkes ödül alır.

### 11.7 Robux paketleri (G46)
- **Üç kalıcı game pass:**
  - 2x Leaves ve 2x kap kapasitesi: ~3–5 Robux;
  - 4x: 10 Robux;
  - 8x: 50 Robux.
- **Sıralı:** 4x için 2x'e, 8x için 4x'e sahip olunmalı.
- **Sadece en yüksek çarpan geçerli**, çarpılmaz.
- Yağmur 2x'i ve Leaf Bonus geliştirmesiyle nasıl birleşeceği G46'da netleşir. Öneri: çarpılır, ama kap kapasitesi bir üst sınırla.
- Başka gelir yok (kullanıcı kararı).
- Fiyatları kullanıcı Creator Hub'da girer. Satın alma `MarketplaceService` ile sunucuda doğrulanır.

### 11.8 Kullanıcı kararı: daha çok bölge (2026-12-13)
- **Sorun:** hortum oyunu ~3 saatten ~2.5 saate indiriyor.
- **Karar:** hortum fiyatı ve hızı aynı kalır, oyun **daha çok bölgeyle** uzar. Kullanıcı ilk olarak "5 kat" dedi, sonra sayıyı planlamaya bıraktı.
- **Planlama önerisi:** dışa **halka 6 (24 bölge) ve halka 7 (28 bölge)**, toplam **60 → 112 bölge**.
  - Aynı elmas düzen, Id 61–112, kuralla üretilir.
  - Yeni halkalarda `Required` daha yüksek (oyuncunun elinde hortum, kule ve otomasyon var). G44b ölçer.
  - Hedef toplam süre ~4–4.5 saat.
- **Etkilenenler:**
  - harita ve `Ground/Sand` (kum en az ~1.400 stud);
  - tepe ve kayalar halka 7'nin dışına;
  - zemin parçaları ve doku bütçesi (G39);
  - akış (`StreamingTargetRadius`), öbek gizleme;
  - kayıt (`reconcile` ile 112 bölge, `Version` artmaz) ve boyutu;
  - bölge attribute çoğaltması (girişte maliyet);
  - otomasyon ve boru menzili;
  - bitki setleri (`PlantSets[6]`, `[7]`), hayvan türleri (G43, halkaya göre);
  - görevler (G40: "Green the whole desert", G44: 5 halkalık tur adımı → 7 halka);
  - pasif gelir (`ZoneIncome`);
  - performans (telefon).

### 11.9 Kullanıcı istekleri: dron, giriş ödülü, görünümler (2026-12-13)
- **Dron (G47):**
  - Mağazadan Leaves ile alınır, seviyeli. Seviye hızı ve depoyu artırır. Sayı sınırlı (ör. 1–3, Config).
  - Oyuncu dronu **bir bölgeye gönderir**. Dron orada yukarıdan uçarak kuru yerleri **4 kutu (2x2 hücre) 4 kutu** yavaş yavaş sular. Oyuncu bu sırada başka yerde oynar.
  - **Kendi deposu var:** bitince vahaya (ya da bağlı kanala) uçup dolar, geri döner.
  - Sunucu otoriter. Su G39 hücre kuralıyla yazılır, sığmayan su harcanmaz.
- **Günlük giriş ödülü (G48):** 7 günlük seri, artan Leaves. **Seri bozulmaz:** gün kaçırılırsa kalınan yerden devam eder. 7'den sonra başa döner. 7. gün özel ödül (G49'dan bir görünüm).
- **Rebirth (G48):** şimdi yapılmaz. Oyunda "Coming soon" olarak tanıtılır (ör. 112 bölge bitince ve mağazada kilitli bir kart: "Rebirth: coming soon").
- **Görünümler (G49):** kap ve deve görünümleri, Robux yok. Kullanıcı edinme yolunu seçmedi. Planlama kararı: çoğu mağazada Leaves ile, birkaçı ödül (7. gün girişi, halka bitirme, hikaye sonu).
- **Seçilmeyenler (şimdilik yok):** ekim seçimi, hasat, süsleme, vaha köyü, başarımlar/rozetler, haftalık etkinlik, su rengi, evcil hayvan, liderlik tablosu, kuyu, engeller, eğim.
- **Sıra:** G47 dron → G48 giriş ödülü + Rebirth tanıtımı → G49 görünümler → G34.

## 10. M4 planı (2026-12-11)
### 10.1 Kullanıcı kararları
- **Lobi:** ayrı lobi place'i (bölüm 3'teki tasarım). Parti pedleri, birlikte reserved sunucuya ışınlanma.
- **Cila (M4'te):** sadece kuru yer ıslanır (9.3), kalan kuru yer ipucu ve fıskiye köşeleri (5.5.21), tabela ve UI cilası. **M4 dışında (M5'e):** deve oturma pozu, borunun yapının üstünden geçmesi.
- **Ses:** temel set. Doldurma, dökme, yeşillenme, bölge tamamlama, satın alma, çöl rüzgârı ve vaha ambiyansı. Müzik yok. Roblox'un ücretsiz ses kütüphanesinden, Audio API ile (5.1).
- **Yayın:** M4 sonunda herkese açık yayın. Arkadaşlarla (çok oyunculu) test yayından hemen önce (G31, 9.6 kararı).

### 10.2 Tasarım kararları
- **Sadece kuru yer (G25):** oyuncu dökümünde ayağın altı (döküm noktasının `DryCheckRadius` içindeki karolar) tamamen doluysa döküm reddedilir ("Move to dry sand"). Kuru yerdeyse su yine en yakın kuru karolara, `PourRadius` içinde gider (büyük kaplar sığsın diye). Böylece ıslak yere dökünce uzaktaki kuru karolar yeşillenmez. Otomasyon (`AddAreaWater`) değişmez.
- **Kuru yer ipucu (G25):** bölge `HintThreshold`'u (öneri %75) geçince kalan kuru karolar hafifçe belirginleşir (zemin rengi veya küçük işaret). Mesh'e her karede yazılmaz (G18b kuralı).
- **Ses (G27):** sesler istemcide çalar, sunucu yeni remote eklemez. Mevcut attribute ve olaylar dinlenir (`Water`, `PourSeq`, `Completed`, satın alma sonucu). Ses Id'leri ve ses düzeyleri `AudioConfig`'te.
- **Lobi (G30):** Rojo'da ikinci proje (`lobby.project.json`, `lobby.rbxl`), ortak kod `src/shared`'den. Çöl place'i teleport verisinden host'u okur, veri yoksa bugünkü gibi ilk giren host olur (Studio testi). Reserved server ışınlaması sadece yayınlanmış oyunda çalışır, bu yüzden G30'un son testi kullanıcının özel yayınıyla yapılır.

### 10.4 M4 durumu (2026-12-11, G31 sonrası)
- **Yayında (özel):** deneyim "Green the Desert" (universe 10784755177), erişim Playtest/Limited. Lobi (başlangıç) `99070208938467`, çöl `130480777741764` (`LobbyConfig`'te). API Services ve Mesh/Image APIs açık, RTBF şablonları girildi, açıklama girildi.
- **Gerçek yayında geçti (tek kişi, PC):** lobi → ped → çöl, kayıt kalıcılığı (Lobby ile dönüş ve oyunu kapatıp girme), hızlı çık-gir kilit testi, mesh zemin. Gözlem: çölden lobiye dönüş yüklemesi biraz uzun (hata değil).
- **Çalışma düzeni değişti:** place'ler artık bulutta, Team Create açık (bkz. KURALLAR 2a ve 8). Repo'daki `togreen.rbxl` / `lobby.rbxl` G30'daki eski kopyadır, artık kullanılmaz.
- **G34'e kalanlar (herkese açmadan önce, kullanıcıya bağlı):**
  - Mağaza görselleri: Studio ve Creator Hub'da "Upload image failed". Kullanıcıya göre Türkiye'deki erişim kısıtlaması. Dosyalar kullanıcının `Downloads/GreenTheDesert_magaza/` klasöründe. Gemini görsellerinde oyunda olmayan kaktüsler ve üçüncü şahıs karakterler var, yanıltıcı sayılabilir: oyun içi ekran görüntüsü tercih edilmeli.
  - Yaş/içerik anketi.
  - Arkadaşlarla test (G31 aşama 3 listesi), iki cihazla kilit testi.
  - Gerçek telefon ve gamepad (5.5.23–5.5.27 açık maddeleri, G29 parçacık bütçesi).
  - Herkese açma (kullanıcının kararı).
  - G33'ten: lobiye çölün ışık ayarlarını kopyalamak (istenirse); gerçek telefonda grafik maliyeti (`Visuals`); harita kenarı duvarı (istenirse).
- Küçük: çöl place'inin adı "Green the desert" (küçük d).

### 10.8 Kullanıcı isteği: fırça izi yeşillenme (2026-12-12)
- **İstek:** yeşillik kare kare (4 stud karo, 8x8 leke) değil, akışın gittiği yolda yuvarlak uçlu, kesintisiz bir iz olarak yayılsın. Referans: kullanıcının gösterdiği temizlik oyunu, fırçanın geçtiği yerde organik bir iz.
- **Kullanıcı kararları:**
  - nişanı gezdirdikçe fırça gibi yuvarlak uçlu, kesintisiz şerit; durunca yuvarlak leke büyür;
  - kenar doğal, hafif düzensiz (dalgalı), yeşilden ıslak kuma yumuşak geçiş;
  - iz çapı **~6 stud** (8x8 leke yerine, daha hassas, oyun biraz uzar);
  - çimen öbekleri ve kuru kum detayları (taş, dal) ize uyar, kare düzeni hiç görünmez.
- **Değişmeyenler:**
  - dökme kuralı (G35b): nişan, `PourRate = 3`, sığmayan su harcanmaz, sunucu otoriter;
  - bölge `Required`, %90 eşik, bonus, Leaves;
  - otomasyon kuralları (yarıçaplı daire doldurma). Görünüşleri de yeni ize uyar.
- **Teknik yön (G39'da kesinleşir):**
  - Mantık ızgarası 4 stud'dan **2 stud**'a iner (bölge başına 1.600 hücre). Fırça hücrelere merkezden uzaklıkla azalan şekilde su yazar.
  - Görünüş hücre değerlerinden yumuşatılmış ve gürültülü bir eşikle çizilir (EditableImage dokusu ya da başka yol). EditableMesh köşe sayısı bütçesi buna izin vermez (5.5.11).
  - Kayıt biçimi değişir (`Version` artar, eski karo verisi hücrelere taşınır).
  - Çoğaltma maliyeti artar (buffer ile).
- **Denge:** 6 stud iz daha ince olduğu için efektif dökme hızı düşer, oyun uzar. G39 ölçer ve raporlar, karar planlamada.

### 10.7 Kullanıcı kararı: nişanlı dökme (2026-12-12)
- **Sıra:** G35b, G36'dan önce yapılır. İkisi de kap görsellerine (`HeldItemController`) dokunduğu için aynı anda yapılmaz.
- **Düşüş yeri:**
  - Su, nişangâhın baktığı yere düşer: kameradan ışın.
  - Erişim sınırı `PourReach` (öneri ~14 stud). Daha uzağa ya da gökyüzüne bakınca erişim sınırındaki zemin noktası kullanılır.
  - Kabın ağzından o noktaya akan su görünür.
- **Leke:** su sadece düştüğü **8x8 stud** lekeyi (2x2 karo) yeşillendirir, yana yayılmaz. `PourRadius` ve `DryCheckRadius` ile çevreye dağıtma oyuncu dökümünde kalkar.
  - Bir leke bugünkü dengeyle ~1.35 su ister, saniyede 3 suyla ~0.5 sn'de dolar.
  - Oyuncu akışı gezdirerek boyar.
  - Kullanıcı "tek karo" (4x4) yerine bunu seçti, çünkü tek karo saniyede ~9 karo gezdirmeyi gerektirirdi.
- **Hız:** `PourRate` 10 → **3** su/sn. Kova ~4 sn, Tank Cart ~18 sn.
- **Yeşil ya da dolu leke:** su görsel olarak akar ama **kaptan eksilmez** ve hiçbir şey olmaz. Leke kısmen doluysa sadece sığan kadar harcanır. Uyarı yok ya da çok seyrek.
- **Değişmeyenler:**
  - otomasyon (fıskiye, pompa, `AddAreaWater`);
  - tamamlanma eşiği (%90), bonus;
  - kuru yer ipucu (`DryHint`);
  - Leaves kazancı, dökülen su başına.
- **Sunucu otoriter:**
  - İstemci nişan noktasını yollar.
  - Sunucu noktayı karakterin erişimine (+ tolerans) ve bölgeye kısar.
  - Hız sınırı G32'deki birikmiş hakla.
- **Herkeste görünür:** dökme durumu ve nişan noktası sunucudan yayınlanır (ör. Player attribute `Pouring`, `PourAim`). Başkası yeşil yere döktüğünde de akış görünür.
- **Denge riski:**
  - Elle dökülen su (~7.470) 3 su/sn ile ~41 dk eder, bugün ~12.5 dk.
  - Tahmini toplam ~150+ dk, hedef 2 saat (140 dk üst sınır). **Karar (G35b sonrası): hedef ~3 saate çekildi, sayılar değişmedi (9.7).**
  - G35b ölçer ve öneri yazar (ör. `Required` düşürme ya da kap başına hız). Denge sayısı değişikliği planlamada kullanıcıyla karar verilir.

### 10.6 Kullanıcı istekleri: araç cilası (2026-12-12)
- **Durum (G38 sonrası):** tur bitti. G35, G35b, G36, G37 ve G38 tamam, kullanıcı hepsini onayladı. Sıradaki: G34 (herkese açmadan önce) ya da yeni istekler.
- **Sıra:** G35 kaplar → G36 eller → G37 yapılar → G38 deve. G34 (herkese açmadan önce) bu turdan sonra.
- **Genel kural:**
  - Hepsi **herkeste görünür**: başkasının kabındaki su, sallanma, dolum, yapı hareketi, deve yürüyüşü.
  - Görseller istemcide kurulur, mevcut attribute'lardan (`Container`, `Water`, `Capacity`, yapı `Level`/çalışma durumu) beslenir. Yeni remote ancak gerçekten gerekirse eklenir.
  - Oyun kuralı ve denge sayıları değişmez.
  - Low-poly stil korunur, telefonda hafif kalır (150 stud uzaklık sınırı, kare başına bütçe).
- **G35 Kaplar (8 kap):**
  - daha detaylı low-poly modeller (kulp, çember, tahta/metal);
  - kabın içinde `Water / Capacity` oranında yükselen turkuaz su yüzeyi;
  - yürürken ve koşarken iniş-kalkış ve yana sallanma, dururken hafif nefes;
  - vahada ya da kanalda dolarken kap suya daldırılıp kaldırılır, damlalar düşer;
  - dökerken kademeli eğilme (su azaldıkça daha çok), bitince kısa silkelenme;
  - dolu kaptan ara sıra damla, döküm sonrası ağızdan süzülen damla;
  - yeni kap alınınca ya da Carry/Fill geliştirilince kısa parlama ve ses.
- **G36 Eller:**
  - Birinci şahısta avatarın **kendi kolları** (ten rengi, kıyafet) kabı tutar.
  - Başkaları da aynı tutuşu görür.
  - Tutuş türleri: `Hand`, `Chest` (Barrel), `Push` (Tank Cart). Barrel ve Tank Cart'ta eller kaba değer (IKControl ya da rehberdeki güncel yol, 5.5.25 açık maddesi).
- **G37 Yapılar:**
  - pompa kolu ya da çarkı ve fıskiye başlığı sadece çalışırken hareket eder;
  - seviyeye göre değişen model (Lv1 tahta → Lv5 metal, daha büyük);
  - bağlı borularda akış yönünü gösteren hafif hareketli çizgi ya da ışık;
  - konunca yerden yükselme, toz ve ses.
- **G38 Deve:**
  - yürüme animasyonu (bacak, baş, hörgüç), dururken kuyruk ve kulak;
  - binen oyuncu sırtta düzgün oturur (M5'ten öne alındı);
  - eyer, su tulumları, renkli örtü, taşıdığı su görünür;
  - birinci şahısta devenin boynu ve başı görünür, yürüdükçe sallanır.

### 10.5 Kullanıcı istekleri: kontroller ve grafik (2026-12-11, yayın sonrası)
- Sıra: G32 (kontroller) → G33 (grafik) → G34 (herkese açmadan önce kalanlar).
- **Mağaza Tab ile açılır:** Mağazaya yürümek gerekmez. Tab mağazayı açar/kapatır. Roblox'un oyuncu listesi (PlayerList core GUI) gizlenir, Leaves zaten HUD'da. Telefonda HUD'da bir mağaza düğmesi, gamepad'de bir tuş olur. Vahadaki mağaza tezgâhı ve prompt'u da çalışmaya devam eder.
- **İmleç:** birinci şahısta ekranın ortasında fare imleci görünmez, sadece nişangâh noktası kalır (menü açıkken imleç görünür).
- **Dökme:** sol tık (Pour) **basılı tutuldukça** su akar, bırakınca durur, kapta kalan su kalır.
  - Hız **sabittir** (öneri `PourRate` ~10 su/sn). Büyük kap daha uzun sürer: Spoon anında, Tank Cart (Carry ile 54) ~5 sn.
  - Sunucu otoriter kalır. Akan su `DryCheckRadius`/`PourRadius` kurallarıyla oyuncunun o anki konumuna gider, yürürken dökmek mümkün.
  - Denge etkisi (tur başına ek süre) ölçülür. Toplam süre 2 saat hedefinden çok saparsa sadece raporlanır.
- **Grafik cilası (G33):**
  - ışık ve atmosfer: güneş, gölge, hafif pus, gökyüzü, renk düzeltme, hafif parlama;
  - uzak manzara: harita kenarında uzak tepeler, dünyanın bittiği yer görünmez;
  - yeşillik zenginliği: tamamlanan bölgelerde daha çeşitli ve rüzgârda hafif sallanan bitkiler;
  - kum detayı: rüzgâr izleri, küçük taşlar, kuru dallar.
  Telefonda hafif kalmalı.

### 10.3 Kullanıcı kararları: birinci şahıs, modeller, su (2026-12-11, G27 sırasında)
- **Sıra:** lobiden önce, M4'e eklendi. G27 (ses) → **G28** (birinci şahıs + modeller) → **G29** (su görselleri) → G30 (lobi) → G31 (yayın).
- **Kamera:** oyun **hep birinci şahıs**. Sadece yapı ve boru yerleştirirken kamera geçici olarak kuşbakışına çıkar, yerleştirme bitince birinci şahsa döner. Telefonda ve gamepad'de de aynı.
- **Elde modeller:** 8 kabın her biri low-poly bir model. Birinci şahısta elde görünür, dökerken eğilir. Diğer oyuncular kabı karakterin elinde görür. Büyük kaplar (Barrel, Tank Cart) iki elle veya itilerek taşınıyormuş gibi durabilir. Kap içinde su seviyesi **yok** (kullanıcı seçmedi).
- **Deve:** devedeyken birinci şahısta devenin kafası ve boynu önde görünür.
- **Su görselleri (G29):** gerçek akışkan simülasyonu yok, görsel taklit yapılır:
  - **Dökerken akan su:** kap eğilir, ağzından yere kavis çizen bir huzme ve damlalar akar, yerde sıçrar. Büyük kapta akış kalın ve uzun.
  - **Canlı vaha suyu:** yüzey dalgalanır, oyuncu girince halka dalga ve sıçrama olur.
  - **Fıskiye ve pompa suyu:** fıskiye dönerek fışkırtır, pompa akıtır. Mevcut `StructureFxController` geliştirilir.
- **Performans:** su görselleri telefonda hafif kalmalı. G18b kuralı geçerli: ortak zemin mesh'ine her karede yazılmaz. Vaha yüzeyi için ayrı, küçük bir mesh veya doku animasyonu kullanılır.

## 8. M2 planı (2026-12-10)

### 8.1 Girdiler
**Kullanıcının M1 oynanış gözlemleri:**
- Oyun genel olarak iyi.
- Döktüğüm yer **anında** yeşillenmeli, kaşıkla bile küçük bir leke. Şu anki rastgele karo sırası döküm ile görüntü arasındaki bağı koparıyor.
- Bölgenin içi daha ayrıntılı olmalı (daha çok, daha küçük karo).
- İstediğim bölgeye dökebilmeliyim (kilit olmasın).
- Bölgeler yan yana olsun, aralarında boş alan olmasın.
- Bölge %90 sulanınca tamamen yeşillensin ve tamamlansın.
- Referans: Roblox'taki "Clean the Moon". Oradan sadece **mekanik fikir** alınır, isim, görsel ve içerik alınmaz: araç neye değerse orası anında temizlenir, alan "boyanır". Araç genişliği ve taşıma kapasitesi yükseltilir.

**G07'den:** M1'de mesafe gerilimi yoktu (3 bölge vahaya eşit uzaklıkta). M2 kap fiyat önerisi (Bucket 2.000, Watering Can 6.000, Jerrycan ~20.000, Barrel ~75.000, Tank Cart ~300.000) yeni harita ve yeşillenme modeli yüzünden sadece başlangıç noktasıdır, G13'te yeniden hesaplanır.

### 8.2 Tasarım kararları
- **Rojo (G08):** M2'nin başında kurulur. Bundan sonra kod repo'daki dosyalarda düzenlenir, Studio'ya Rojo ile gelir. Harita, UI nesneleri, Remotes, InputContexts ve StyleSheet place dosyasında kalır. Çalışma kuralları G08 raporundan sonra `KURALLAR.md`'ye eklenir.
- **Elmas harita (G09):** vaha merkez hücrededir (su, mağaza, spawn). Bölgeler aynı boyutta kare hücrelerdir ve birbirine bitişiktir. Bölgenin halkası = vahaya Manhattan uzaklığı: halka 1 = 4 bölge (kuzey, doğu, güney, batı), halka 2 = 8 bölge, halka 3 = 12 (M3, şimdiden yer bırakılır). Hücre ve karo boyutu `GameConfig`'tedir. Öneri: hücre 80 stud, karo 4 stud → bölge başına 20x20 = 400 karo, 12 bölgede ~4.800 karo. Kesin değer G09'da performansa göre seçilir.
- **Kilit yok:** `Unlocked`, kilit kenarı ve `ZoneLocked` hatası kaldırılır.
- **Döküldüğü yerde yeşillenme (G10):** her karonun su ihtiyacı `Required / karo sayısı`. Döküm oyuncunun durduğu noktadan başlar: su önce ayak altındaki karoya, sonra mesafeye göre en yakın dolmamış karolara dağılır. Dolan karo hemen yeşile döner, kısmen dolan karo "ıslak kum" tonu alır. Su boşa gitmez: bir bölgede dolmamış karo kalmadıysa döküm reddedilir. Kaşık küçük bir leke, büyük kap büyük bir daire yeşertir.
- **Tamamlanma:** `Progress >= Required * CompletionThreshold` (0.9, `GameConfig`). Kalan karolar dalga halinde yeşillenir, bonus `Required * CompletionBonusRatio` (değişmedi) çöldeki herkese verilir.
- Karo durumu sunucuda tutulur ve host'un çöl verisine yazılır. Veri biçimi ve istemciye yayın yöntemi G10'da seçilir (DataStore boyutu ve replikasyon maliyeti raporlanır).
- **Gelir:** 1 su = 1 Leaves. Yaprak çarpanı oyuncunun kazandığı tüm Leaves'e (döküm + bonus) uygulanır. Kesirli kısım kaybolmaz (G11'de çözülür).
- **Geliştirme formülleri (G11):** yürüyüş hızı = taban × (1 + 0.08 × seviye); dolum süresi = taban × 0.93^seviye; kapasite = floor(taban × (1 + 0.10 × seviye)); Leaves çarpanı = 1 + 0.10 × seviye. Fiyat = taban fiyat × 1.6^seviye. Taban fiyatları G13 belirler.
- **Veri ve görüntü ayrıdır (2026-12-10):** Sunucudaki karo ızgarası suyun hesabı, kaydı ve ağ yayını içindir, oyuncu onu görmez. İstemci aynı veriyi istediği gibi çizebilir. Kare karo görüntüsü kalıcı değildir:
  - **G12:** yeşillenen karoların üstüne sınırlarını aşan çimen öbekleri ve çiçekler konur, leke kenarları doğal görünür.
  - **G15 (ileride, eski adı G14):** her bölgenin zemini tek bir low-poly üçgen yüzey (EditableMesh) olur, üçgenler sulandıkça çimene döner. 4.800 parçayı 12 yüzeye indirir, telefon performansına da yarar. Telefon FPS testi kötü çıkarsa M2 sonunda, iyi çıkarsa M4'te (cila) yapılır. Roblox Terrain ve daha küçük karolar düşünüldü ama seçilmedi: Terrain'in gerçekçi görüntüsü low-poly tarza uymuyor, küçük karolar parça sayısını 4 katına çıkarıyor.
  - Bu yüzden G10'daki karo verisi, çizim yönteminden bağımsız tasarlanmalıdır.
- **Uzak bölgelerde ilerleme hissi (G10 gözlemi):** Zone 12'de bir karo ~137 su istiyor, Cup ile dökünce tek karo zar zor koyulaşıyor. G12 döküm noktasında görsel bir ıslak halka/sıçrama ekler (su hesabı değişmez). G13 halka 2'nin karo ihtiyacını oyuncunun o sırada sahip olduğu kapla birlikte düşünür: hedef, her dökümde en az birkaç karonun gözle görülür değişmesi.
- **G13 için G11 girdileri:** Spoon'un kapasitesi 1 olduğu için `floor(1 × 1.1)` = 1, Carry Spoon ile ancak seviye 10'da fark yaratır. Geliştirme taban fiyatları (40/60/100/150) geçicidir.
- **G13 için G12 girdileri:** `Required` değerleri çok dengesiz (Zone 1 hedef 135, Zone 5 ~5.4K, Zone 12 ~49.5K). Efektler sayesinde küçük dökümde de geri bildirim var, ama hedef "her dökümde birkaç karo gözle görülür değişsin" hâlâ denge işidir. Telefon FPS'i M2 sonunda ölçülüp G15 kararına girmeli (istemci parça sayısı 7.518).
- **Döküm yarıçapı (2026-12-10, G13'ün bulgusu):** G10'daki dağıtımın mesafe sınırı yoktu: oyuncu bölgenin kenarında durup tüm bölgeyi doldurabiliyordu (simülasyonda 87 yerine 75 dk) ve leke döküm noktasından uzakta beliriyordu. Karar: su sadece döküm noktasına `PourRadius` mesafedeki dolmamış karolara gider. Sığmayan su kapta kalır (Leaves sadece kabul edilen su için). Hiç yer yoksa döküm reddedilir ve oyuncu "Move to dry sand" görür. Yarıçap, en büyük kapla tek dökümün kaplayacağı karo sayısından geniş olmalıdır (G14).
- **M3 için G13 girdileri:** geliştirmeler M2 sonunda neredeyse dolu (8–9/10), M3'te ana harcama yeri otomasyon olmalı veya `MaxLevel` artmalı. Zone 2–3 M2'nin en yavaş kısmı (ilk geliştirme 17. dk). Halka 2'nin düz bölgeleri köşegenlerin 2 katı uzak, Zone 5 muhtemelen en sıkıcı bölge.
- **Hedef süre:** yeni bir oyuncu tek başına 12 bölgeyi **~1.5 saatte** bitirir. Kaba dağılım: halka 1 ~25 dk, halka 2 ~65 dk. Tank Cart (ve belki Barrel) M2 içinde alınamayabilir, M3'e kalır. Kesin sayılar G13'ün simülasyonundan gelir.

## 9. M3 planı (2026-12-10)

### 9.1 Kullanıcı kararları
- Dört otomasyonun dördü de M3'te: pompa, deve taşıyıcı, kanal, fıskiye.
- Otomasyon suyunun Leaves'i ve pasif gelir **o an çöldeki herkese** gider.
- **Çevrimdışı kazanç yok** (4.4'teki "8 saat, %50" iptal).
- **Halka 3** eklenir (12 bölge), M3 aktif oyun **~2 saat**. Toplam oyun ~3.5 saat.

### 9.2 Tasarım kararları
- **Önce zemin (G15):** halka 3 karo sayısını 9.600'e çıkarır, parça sayısı ~15K olurdu. Bu yüzden tek parça low-poly zemin (eski "ileride" G15) halka 3'ten **önce** yapılır, telefon testinin sonucu beklenmez. Sunucu karo konumlarını haritadaki parçalardan değil hesapla bulur. Karo verisi, kayıt ve yayın (5.5.6) değişmez.
- **Yapılar çöle aittir:** host'un çöl verisindeki `Structures` listesinde durur. Çölde olan herhangi bir oyuncu kendi Leaves'iyle kurabilir ve yükseltebilir. Salt okunur açılan çölde (5.5) kurma ve yükseltme kapalıdır.
- ~~**Sabit yuvalar:**~~ (9.4 ile kalktı, yapılar serbest yerleştirilir) serbest yerleştirme yok (mobilde kolay, sunucuda doğrulaması basit). Her yapı türünün yuva kuralı `StructuresConfig`'te: pompa ve kanal her bölgenin vahaya bakan kenarında birer yuva, fıskiye tamamlanmış bölgede bir yuva, develer vahadaki ahırda (en fazla N). Yuvada ProximityPrompt ile kurma/yükseltme menüsü açılır.
- **Seviyeler:** her yapının seviyesi vardır (hız/kapasite artar). Fiyat ve etki `StructuresConfig`'te. M2 sonunda geliştirmeler neredeyse bittiği için (5.5.9) M3'ün ana harcama yeri yapılardır.
- **Otomasyon suyu:** `ZoneService`'e otomasyon için ayrı bir su ekleme yolu açılır:
  - Pompa ve fıskiye **yarıçapsız** döker: su yapının konumundan en yakın kuru karolara gider, yeşil alan yapıdan dışa doğru büyür.
  - Deve oyuncu gibi döker: hedef bölgede kuru alana yürür, `PourRadius` geçerlidir.
  - Otomasyon suyu 1 su = 1 Leaves olarak çöldeki her oyuncuya `AwardLeaves` ile verilir (her oyuncunun kendi Leaf Bonus'u). Oyuncunun `TotalPoured` istatistiğine sayılmaz.
  - Sunucu yükü için yapılar her karede değil, belli aralıklarla (ör. 1 sn) toplu döker.
- **Pasif gelir:** tamamlanmış her bölge saniyede `Income` kadar Leaves üretir (`ZonesConfig`), çöldeki herkese. HUD'da küçük bir "Leaves/s" göstergesi.
- **Tank Cart** M3'te alınır. Tank Cart'ın büyük dökümleri `PourRadius`'a sığmayabilir (5.5.10), G22 yarıçapı veya dengeyi buna göre ayarlar.
- **Çok oyunculu:** her oyuncu çöldeki otomasyon suyundan tam Leaves alır, kalabalık çöl daha kazançlıdır (bilerek). Denge tek oyuncuya göre yapılır.

### 9.4 Kullanıcı kararları: yeniden tasarım (2026-12-10, G18'den sonra)
- **Her bölge 150 su ister** (Zone 1 ile aynı). `Required` değişikliği fiyatlarla birlikte **G22'de** yapılır, çünkü Leaves = dökülen su: 150'lik 24 bölge bütün oyunda ~5.000 Leaves eder ve mevcut fiyatlarla (kova 1.000, Tank Cart 1.2M) oyun kilitlenir. O zamana kadar oyun mevcut sayılarla test edilir. Kullanıcı bunu oyunun kısalacağını bilerek seçti. Kapların, geliştirmelerin ve yapıların fiyatları buna göre G22'de baştan kurulur. 4.3'teki `Required` listesi ve G13 dengesi geçersizdir. İlerleme hissini artık uzaklık ve yeni bölgeler taşır.
- **Bütün yapılar serbest yerleştirilir:** mağazadan alınır, oyuncu çölde istediği yere koyar. G17'nin sabit yuvaları (`StructureSlots`) kalkar.
- **Fıskiyenin suya bağlantısı gerekir:** oyuncu vahadaki sudan fıskiyeye **boruyu kendisi döşer** (parça parça). Bağlı olmayan fıskiye çalışmaz.
- **Deve binektir:** su taşımaz, oyuncu biner ve hızlı gider. Mağazadan alınır.
- **Kanal kalır:** boruya bağlı bir dolum havuzu, oyuncu kabını orada doldurur.
- **Pompa ve fıskiye (kullanıcı kararı):**
  - İkisi de **boru ister**, bağlı değilse çalışmaz. Borular vahadan başlar.
  - Konduğu yerin çevresindeki **daireyi** sular. Su **dairenin dışına taşmaz**: daire dolunca yapı durur. Daire birden çok bölgeye denk geliyorsa sadece dairenin içinde kalan karolar sulanır.
  - Pompa ile fıskiyenin farkı (yarıçap, hız, fiyat) G19'da önerilir, G22'de kesinleşir.
  - Yapılar çöle aittir (9.2'deki kural aynı), yükseltme yerinde yapılır.

### 9.5 Denge ayrıldı (2026-12-11, kullanıcı kararı)
- **G23'e girdiler (G22 raporu):** `ConnectDistance` çok küçük (boru ucu yapıya 6 stud kalınca bağlanmıyor), en az 4–6 olmalı veya uç yapıya yapışmalı. 24 bölge tamamken pasif gelir 372/sn, otomasyon Leaves'inin (20–200/sn) yanında çok büyük. 150 su ile Leaves'in neredeyse tamamı bonus ve pasif gelirden gelir. Boru 50/stud yapıların yanında önemsiz. Kanal L1 bonusu 0. Pompa/fıskiye daireleri erken bölgelerde saniyeler içinde dolar.
- (Güncelleme 9.7: denge işi **G24**'e kaydı, G23 halka 4–5 haritasıdır.) G22 sadece pasif gelir ve M3 test turudur. Bütün denge işi (150 su, kap/geliştirme/yapı/boru/deve fiyatları, pasif gelir miktarları, `ConnectDistance` vb.) **G23**'e taşındı. Kullanıcı dengeyi sonra düşünecek, G23 o zaman planlanır.
- Kodda ve bu planda "geçici, G22" yazan sayıların hepsi artık G23'ün işidir.

### 9.7 Denge kararları (2026-12-11, kullanıcı)
- **Hedef:** yeni bir oyuncu bütün bölgeleri tek başına **~2 saatte** bitirir. **Güncelleme (2026-12-12, G35b sonrası, kullanıcı):** nişanlı ve yavaş dökmeyle tahmin ~170–180 dk. Kullanıcı süreyi kısaltacak değişiklikleri (kap boyuna göre leke/hız, %80 eşik) istemedi: hedef **~3 saat**, her kap 2x2 leke ve 3 su/sn.
- **Bölge sayısı: 60** (5 halka: 4 + 8 + 12 + 16 + 20). Bölge boyu aynı (80x80, 400 karo). Halka 4–5 **G23**'te eklenir. Bir bölge ortalama ~2 dakika.
- **Her bölge 150 su** ister ve **her yer aynıdır:** 1 su = 1 Leaves her bölgede, halka çarpanı yok. Bütün fiyatlar bu ekonomiye göre baştan kurulur (G24).
- **Kapların kapasitesi küçülür:** en büyük kap bir bölgenin ~1/4'ünü doldurur. Her bölgeye birkaç sefer gerekir.
- **Pasif gelir:** her tamamlanmış bölge **aynı, küçük** miktarı verir (halka farkı yok). Ana para su dökmekten gelir.
- **Otomasyonun rolü:** uzak bölgeler için yardım. Yakın bölgeleri elle bitirmek daha hızlıdır. Dış halkalara yaya taşımak çok uzun sürer, orada boru + fıskiye/kanal asıl yol olur. Deve de yürümeyi kısaltır.
- Bölge bonusu (`CompletionBonusRatio`), geliştirmeler, yapı/boru/deve fiyatları, `ConnectDistance` ve Tank Cart G24'te bu çerçeveye göre kurulur. **Kuruldu, bkz. 5.5.21.** Ek kullanıcı kararı (G24 sırasında): yapı ve boru kaldırınca iade %100.

### 9.8 Kullanıcı testi (2026-12-11, G23 sonrası)
- **Hata:** "Yerlerin yeşile dönmesi biraz bozulmuş." Ayrıntı henüz yok. Şüpheliler: G23'ün öbek gizleme/yeniden kurma kodu (`ZoneController`), 3 mesh'e bölünme, G18b'nin seyrek yayını. G24'ten sonra kullanıcıdan ne gördüğü (hangi bölge, döküm mü otomasyon mu, renk mi öbek mi, ekran görüntüsü) alınıp **G23b** yazılacak.
- **Çözüldü (G23b):** kök neden 3 mesh'e bölünmede zemin renginin kaymış konuma çizilmesiydi (gecikme değil). Düzeltme sonrası öbek ve yeşil aynı yerde, kullanıcı gözle onayladı.
- **Ders:** zemin/görsel değişikliklerinde Play'de ekran görüntüsü alınmalı (sayısal kontrol kaymayı göstermedi). `screen_capture` Studio penceresi simge durumundayken siyah gelir, pencere öne alınınca çalışır.
- **Ayrıntı (kullanıcı, G24'ten sonra):** çimen öbekleri çıkıyor ama zemin yeşil değil, yeşil geç geliyor. Her bölgede, hem elle dökümde hem fıskiyede. Görev `GOREVLER/G23b.md`.

### 9.6 M3 durumu (2026-12-11)
- M3'ün özellikleri bitti (G15–G22). Kalan: **G23 denge** (kullanıcı sonra karar verecek).
- **Kullanıcı kararı (2026-12-11):** arkadaşlarla (çok oyunculu) test **en sona** bırakıldı. 2 oyunculu maddeler o zamana kadar açık kalır, sonraki görevler bunları beklemez.
- **Kullanıcının elle denemesi gerekenler (M3):**
  - [ ] Telefon: "+X/s" etiketi, Pour/Mount/Place düğmeleri, FPS (zemin mesh + 20 yapı), ilk "Place" dokunuşundaki iptal (G19), dokunarak onay.
  - [ ] 2 oyuncu (Server & 2 Clients): yapıyı diğeri görüyor mu, pasif gelir ikisine de geliyor mu, deve, salt okunur çöl ("Only in your own desert").
  - [ ] Gamepad: Y (panel), X (deve), Y (boru kaldır), L1 (Done), R2.
  - [ ] Gözle: boru uzunluk/fiyat etiketi, tabela çakışmaları, döküm ve tamamlanma animasyonları.
- **Cila listesi (M4):** deve üstünde oturma pozu, boru yapının üstünden geçebiliyor, "Connected!" toast'u kayıt yüklenince bir kez çıkabiliyor, tabela uzaklığı, "sadece kuru yer ıslansın" gözlemi (9.3).

### 9.3 Açık işler (M2'den)
- **Çözüldü (G25, 5.5.22).** Kullanıcı gözlemi (2026-12-10, oyun denendi): zaten yeşil olan yere dökünce su 16 stud yarıçaptaki başka kuru karolara gidiyor ve oyuncunun döktüğü yerde olmayan alanlar yeşilleniyor. İstenen: **sadece ayağın altındaki kuru yer ıslanır.** Öneri: ayağın altındaki karo doluysa döküm reddedilir (`NoDrySand`), su sadece ayağın hemen çevresine (ıslak disk boyutu, ~6–8 stud) yayılır, `PourRadius` buna göre küçülür. Tank Cart gibi büyük dökümler sığmazsa kapta kalır. Kullanıcı kararı: şimdilik böyle kalır, son cila aşamasında tekrar düşünülür.
- Kullanıcı testleri (7. bölümdeki liste): efektlere gözle bakmak, %90'daki son kuru karoları bulmak, telefonda FPS, 2 oyunculu test.
- Halka 1 ~32 dk (hedef ~25), gerçek oynanıştan sonra tekrar bakılır.
