# Her görev için ortak kurallar

1. Önce `PLAN.md`'yi, sonra görev dosyasını oku.
2. Roblox Studio MCP: `list_roblox_studios` ile çöl place'ini (G31'den beri bulut place'i, deneyim "Green the Desert"; lobide çalışılacaksa lobi place'ini) seç. Studio açık değilse kullanıcıdan deneyimdeki place'i açmasını iste (yerel `.rbxl` dosyaları eskidir, açılmaz). Kod yazmadan önce `get_best_practices` çağır. Görev dosyasında adı geçen skill'leri yükle. Skill ile resmi Roblox rehberi çelişirse **resmi rehber geçerlidir**.
2a. **Rojo (G08'den itibaren):** Kodun tek kaynağı repo'daki `src/` klasörüdür. Rojo dosyaları tek yönlü olarak Studio'ya taşır (dosya → Studio).
    - Oturum başında repo kökünde `rojo serve`'ü arka planda başlat. Lobide çalışılacaksa ayrıca `rojo serve lobby.project.json --port 34873`. Her Studio penceresi kendi portuna bağlanmalı (çöl 34872, lobi 34873); yanlış porta bağlanan pencereye öbür place'in script'leri gelir (G30). Studio'da Plugins > Rojo > **Connect**'e kullanıcı bassın (gerekirse iste). Bağlanınca bir script'in `.Source`'unun dosyayla aynı olduğunu kontrol et.
    - Script içeriği **sadece** `src/` altındaki `.luau` dosyalarında değiştirilir. Studio'da elle, `multi_edit` ile veya `execute_luau` ile `.Source` yazmak, Studio'da script oluşturmak veya silmek **yasaktır** (dosyaya yansımaz, sonraki senkronda ezilir). MCP ile script'ler sadece okunur ve test edilir.
    - Yeni script = yeni dosya: `Name.luau` (ModuleScript), `Name.server.luau` (Script), `Name.client.luau` (LocalScript). Yeni klasöre `{"ignoreUnknownInstances": true}` içeren bir `init.meta.json` konur.
    - Harita, UI nesneleri, Remotes, InputContexts ve `HUDStyle` Studio'da düzenlenmeye devam eder (`execute_luau` ile de olur). G31'den beri bunlar bulut place'inde durur (Team Create kaydeder), repo'ya place dosyası commit'lenmez. Studio'da yapılan nesne değişikliklerini raporda açıkça listele (repo'da izi kalmadığı için).
    - Kural 6b'deki geçici test Script'i Play modunda oluşturulabilir, Rojo Play DataModel'ine dokunmaz. Test bitince silinir.
3. `PLAN.md`'deki klasör yapısına ve isimlere birebir uy. Yeni sistem ya da isim icat etme. Gerekirse raporda "öneriler" diye yaz.
4. Denge sayıları sadece Config modüllerinde durur.
4b. **Oyuncunun gördüğü tüm metinler İngilizce** (UI, BillboardGui, ProximityPrompt, bildirimler, Kick mesajları, DisplayName'ler). Kısa ve sade cümleler kur, Roblox bunları otomatik çeviriyor. Sayıları metne gömme, ayrı etikette göster. Kod yorumları Türkçe olabilir.
5. Görevin kapsamı dışındaki sistemleri yazma.
6. Servis kalıbı: her servis bir ModuleScript'tir ve `Init()` (bağımlılıkları kurar, yield etmez) ile `Start()` (dinleyicileri bağlar) fonksiyonları vardır. `ServerScriptService/Main` önce tüm `Init`'leri, sonra tüm `Start`'ları çağırır. İstemci tarafı `ClientMain` + Controllers için de aynısı geçerlidir.
6a. **`execute_luau` çıktısı:** Bu araç sadece kodun `return` ettiği değeri döndürür, `print` çıktısı sonuca gelmez (Output'a gider). Sonuçları her zaman `return` ile al, örneğin satırları bir tabloya topla ve `return table.concat(t, "\n")`.
6b. **Test yöntemi:** `execute_luau` (Edit/eklenti bağlamı) içinden `require` edilen modül, oyundakiyle aynı kopya değildir ve önbellekten eski kodu dönebilir. Servisleri test ederken Play modunda **geçici bir Script** oluşturup testi orada çalıştır, sonucu `print` ile al (`get_console_output`) ve test bitince Script'i sil. Kaynağı doğrulamak için modülün `.Source`'unu oku.
7. `PLAN.md`'yi değiştirme. Plan değişikliği sadece planlama sohbetinde yapılır.
8. Bitince place'in güncel olduğundan emin ol: Rojo bağlıyken script'ler dosyalarla aynı olmalı (`.Source` kontrolü), Team Create değişiklikleri buluta kaydeder. Canlı oyunun güncellenmesi için **yayınlamak** gerekir: görevin sonunda kullanıcıdan iki place'i (değişen hangisiyse) File > Publish ile yayınlamasını iste, sen yayınlama.
9. **Git:** Commit mesajlarında, PR'larda ve dosyalarda hiçbir Claude/AI izi olmayacak ("Co-Authored-By: Claude", "Generated with Claude Code" vb. **ekleme**). Commit mesajı kısa ve Türkçe olsun, örneğin `G02: kayıt sistemi`. Yazar kimliğini değiştirme. Commit at ama **push yapma**; push'u kullanıcı veya planlama sohbeti yapar.
10. **Rapor:** Raporu `RAPORLAR/Gxx.md` dosyasına yaz (ör. `RAPORLAR/G08.md`), rapor commit'e dahil olsun. Aynı raporu son mesajında da ver. Planlama sohbeti raporu bu dosyadan okur. Kısa tut, kod yapıştırma:
    1. Bitti kriterlerinin durumu
    2. Plandan sapmalar ve nedenleri
    3. Sorunlar ve öneriler
