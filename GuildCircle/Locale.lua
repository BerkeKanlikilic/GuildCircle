-- Locale: every visible text lives here. English is the main language; Turkish is optional.
-- ns.L is one stable table that every file captures at load; ns.ApplyLanguage refills it.
-- Missing keys fall back to English, then to the key itself.
local _, ns = ...

local EN = {
	ADDON = "GuildCircle",
	PREFIX = "|cff66e0b4GuildCircle:|r ",
	TAB_NAME = "GuildCircle",
	POPOUT_TITLE = "GuildCircle",

	-- General
	LOADED = "Loaded. Type /gc help for commands.",
	NOT_LINKED = "You're not in a circle. Type /gc to open GuildCircle.",
	NOT_IN_LINKED_GUILD = "Your guild (%s) isn't part of this circle; others won't see your messages.",
	NOT_READY = "Not connected to the circle channel yet; your message is queued and will be sent once connected.",
	RATE_LIMIT = "Slow down a little: you can send at most one message per second.",
	QUEUE_LONG = "The send queue is long (%d messages). Messages will go out in order, with a short delay.",
	EMPTY_MESSAGE = "Empty messages aren't sent.",
	USAGE_BK = "Usage: /gcc <message>",

	-- Channel
	JOINING = "Connecting to the circle channel...",
	JOINED = "Connected to the circle channel (%d).",
	JOIN_FAILED = "Couldn't join the channel (%s). The key may be outdated or the channel password changed.",
	JOIN_TIMEOUT = "Still not connected. You may have hit the channel limit (10 custom channels); check /gc status.",
	LEFT = "You left the circle.",

	-- Key
	LINK_EMPTY = "The key is empty.",
	LINK_NOT_KEY = "This isn't a GuildCircle key. Keys start with \"GCLINK1:\".",
	LINK_NEWER = "This key was made with a newer GuildCircle version. Update the addon.",
	LINK_OLDER = "This key belongs to an old, unsupported version. Ask the circle's creator for a new key.",
	LINK_CORRUPT = "The key is damaged or incomplete. Paste all of it as a single line.",
	LINK_BAD_GUILDS = "The guild list isn't valid. Each guild needs a name and a 1-8 character tag; names and tags can't repeat.",
	LINK_NO_GUILD = "Join a guild first.",
	LINK_OK = "You joined the circle: %s",
	LINK_SAME = "You're already in this circle.",

	-- Main window
	MAIN_INTRO = "Brings several guilds together in one shared chat.",
	STEP1 = "One player creates a new circle and gets a key.",
	STEP2 = "They share the key with players in the other guilds.",
	STEP3 = "Everyone who pastes the key joins the circle chat.",
	INTRO_NOTE = "Your normal guild chat isn't touched. Write to the circle from its own window or with /gcc.",
	BTN_CREATE = "Create a new circle",
	BTN_HAVE_KEY = "Join with a key",
	CREATE_TITLE = "New circle",
	CREATE_OWN = "Your guild",
	CREATE_OTHERS = "Other guilds to include (exact in-game name)",
	CREATE_ADD = "+ Add another guild",
	CREATE_NAME_HINT = "Guild name",
	CREATE_TAG_INFO = "The short tag stands for the guild in chat, like [CS]. Click a color box to pick that guild's message color.",
	CREATE_BUTTON = "Create and get the key",
	BACK = "Back",
	JOIN_TITLE = "Join with a key",
	JOIN_HELP = "Paste the key you were given below (Ctrl+V).",
	JOIN_BUTTON = "Join",
	STATUS_CONNECTED = "Connected",
	STATUS_CONNECTING = "Connecting...",
	LINKED_KEY = "Key",
	COPY = "Copy",
	COPY_HINT = "Selected. Press Ctrl+C to copy.",
	KEY_SHARE_HINT = "Give the key to players in the linked guilds; they join with \"Join with a key\".",
	OPEN_CHAT = "Open chat",
	HOW_IT_WORKS = "How does it work?",
	TO_TAB = "Move to tab",
	TO_POPOUT = "Move to window",
	TAB_HEADER = "GuildCircle:",
	TAB_CLOSED = "The circle chat tab was closed; the chat moved to its own window.",
	TAB_FAILED = "Couldn't open a new chat tab (the chat window limit may be full). The circle chat stays in its own window.",
	MINI_LINKED = "Circle",
	MINI_CONNECTING = "Connecting",
	MINI_NONE = "GuildCircle: not connected",
	MINI_TIP_LEFT = "Click: GuildCircle window",
	MINI_TIP_RIGHT = "Right-click: chat",
	MINI_TIP_DRAG = "Drag: move",
	OPT_MINI = "Show the small status box",
	SETTINGS = "Settings",
	LEAVE_BTN = "Leave circle",
	LEAVE_TITLE = "Leave the circle",
	LEAVE_YES = "Yes, leave",
	CANCEL = "Cancel",
	NOT_MEMBER_WARN = "Your guild isn't in this circle; others won't see what you write.",
	WELCOME_CHAT = "Installed. Click the minimap button or type /gc to open the window.",
	MINIMAP_TIP_LEFT = "Left-click: chat",
	MINIMAP_TIP_RIGHT = "Right-click: GuildCircle window",
	MINIMAP_TIP_SHIFT = "Shift-click: members",

	-- Members window
	MEMBERS = "Members",
	MEMBERS_OFFLINE = "Show offline members too",
	OFFLINE = "Offline",
	MEMBERS_LOADING = "Offline members are arriving: %s",
	MEMBERS_ALL = "All",
	MEMBERS_SEARCH = "Search name",
	COL_GUILD = "Guild",
	COL_NAME = "Name",
	COL_LEVEL = "Level",
	COL_RANK = "Rank",
	COL_ZONE = "Zone",
	MEMBERS_HINT = "Click a name to whisper. Other guilds update about once a minute.",
	MEMBERS_WAITING = "Waiting for the member list: %s",
	MEMBERS_NO_ANSWER = "No info right now: %s. Someone from that guild has to be online with an up-to-date GuildCircle.",
	MEMBERS_EMPTY = "Nobody to show.",
	MEMBERS_OLD = "Last known list, updating: %s.",
	MEMBERS_OLD_NONE = "Last known list: %s. It updates when someone from that guild is online with GuildCircle.",
	MEMBERS_OLD_TICK = "Tick the box to see it.",
	AGE_NOW = "just now",
	AGE_MIN = "%d min ago",
	AGE_HOUR = "%d h ago",
	AGE_DAY = "%d d ago",

	-- Status
	STATUS_HEADER = "Status",
	STATUS_TRANSPORT = "Transport: %s (channel %s, no. %d, %s)",
	STATUS_READY = "connected",
	STATUS_NOT_READY = "not connected",
	STATUS_QUEUE = "Queue: %d messages, last send result: %s",
	STATUS_GUILD = "  [%s] %s: %s",
	STATUS_GUILDS = "Linked guilds:",
	STATUS_ROSTER_OWN = "your guild, %d members",
	STATUS_ROSTER_KNOWN = "%d members known",
	STATUS_ROSTER_WAIT = "waiting for member list",
	STATUS_PUBLISHER = "Member list publisher (%s): %s",
	STATUS_ME = "Me: %s, guild tag: %s",
	STATUS_TESTMODE = "Test mode on (real channel off).",
	NONE = "none",

	-- Test
	TEST_ON = "Test mode on: left the real channel, messages go through a local loop. Turn it off with /gc test off.",
	TEST_OFF = "Test mode off.",
	TEST_GUILD = "Test Guild",
	FLOOD_DONE = "Processed %d fake messages: %.1f ms (%.3f ms per message).",

	-- Settings
	OPT_TITLE = "GuildCircle",
	OPT_DISPLAY = "Display mode",
	OPT_MODE_TAB = "Chat tab",
	OPT_MODE_POPOUT = "Separate window",
	OPT_TAB_PICK = "Tab: %s",
	OPT_TAB_NEW = "Open a new \"GuildCircle\" tab",
	OPT_COLOR = "Message color for guilds without a color",
	ROLE_LEADER = "Leader",
	ROLE_OFFICER = "Officer",
	OPT_FULLNAME = "Show names with surnames",
	OPT_LINK = "Circle",
	OPT_LINK_NONE = "Not connected",
	OPT_OPEN_MAIN = "Open the GuildCircle window",
	OPT_SHOW_WINDOW = "Show/hide window",
	OPT_MINIMAP = "Show the minimap button",
	OPT_LANGUAGE = "Language",
	OPT_CREDIT = "GuildCircle %s, made by |cffffd100%s|r",
	CONFIRM_LEAVE = "If you leave the circle, you won't see or send its messages anymore. You'll need the key to join again; you may want to copy it first.",

	HELP = {
		"/gcc <message>  write to the circle chat",
		"/gc  GuildCircle window (circle, key)",
		"/gc chat  circle chat window",
		"/gc members  members of the linked guilds",
		"/gc status  status",
		"/gc settings  settings panel",
		"/gc test on||off, /gc fake [text], /gc fakeflood [count]  solo testing",
	},
}

local TR = {
	POPOUT_TITLE = "GuildCircle",

	-- Genel
	LOADED = "Yüklendi. Komutlar için /gc yardım",
	NOT_LINKED = "Bir ortak sohbete bağlı değilsin. Açmak için /gc yaz.",
	NOT_IN_LINKED_GUILD = "Guildin (%s) bu ortak sohbetin guild listesinde yok; mesajların diğerlerine görünmez.",
	NOT_READY = "Ortak sohbet kanalına henüz bağlanılmadı; mesajın kuyrukta, bağlanınca gönderilecek.",
	RATE_LIMIT = "Biraz yavaş lütfen: saniyede en fazla bir mesaj gönderebilirsin.",
	QUEUE_LONG = "Gönderim kuyruğu uzadı (%d mesaj). Mesajlar sırayla, biraz gecikmeli gidecek.",
	EMPTY_MESSAGE = "Boş mesaj gönderilmez.",
	USAGE_BK = "Kullanım: /gcc <mesaj> ya da /bk <mesaj>",

	-- Kanal
	JOINING = "Ortak sohbet kanalına bağlanılıyor...",
	JOINED = "Ortak sohbet kanalına bağlanıldı (%d).",
	JOIN_FAILED = "Kanala katılınamadı (%s). Anahtar eskimiş ya da kanal şifresi değişmiş olabilir.",
	JOIN_TIMEOUT = "Kanala hâlâ bağlanılamadı. Kanal sınırı (en fazla 10 özel kanal) dolmuş olabilir; /gc status ile bak.",
	LEFT = "Ortak sohbetten ayrıldın.",

	-- Anahtar
	LINK_EMPTY = "Anahtar boş.",
	LINK_NOT_KEY = "Bu bir GuildCircle anahtarı değil. Anahtar \"GCLINK1:\" ile başlar.",
	LINK_NEWER = "Bu anahtar daha yeni bir GuildCircle sürümüyle oluşturulmuş. Addonu güncelle.",
	LINK_OLDER = "Bu anahtar artık desteklenmeyen eski bir sürüme ait. Ortak sohbeti oluşturandan yeni anahtar iste.",
	LINK_CORRUPT = "Anahtar bozuk ya da eksik kopyalanmış. Tamamını, tek satır olarak yapıştır.",
	LINK_BAD_GUILDS = "Guild listesi geçersiz. Her guildin adı ve 1-8 karakterlik etiketi olmalı; ad ve etiketler tekrar edemez.",
	LINK_NO_GUILD = "Önce bir guilde katılmalısın.",
	LINK_OK = "Ortak sohbete katıldın: %s",
	LINK_SAME = "Zaten bu ortak sohbettesin.",

	-- Ana pencere
	MAIN_INTRO = "Birden çok guildi tek bir ortak sohbette buluşturur.",
	STEP1 = "Bir kişi yeni bir ortak sohbet oluşturur ve bir anahtar alır.",
	STEP2 = "Anahtarı diğer guildlerdeki oyuncularla paylaşır.",
	STEP3 = "Anahtarı yapıştıran herkes ortak sohbete katılır.",
	INTRO_NOTE = "Normal guild sohbetine dokunmaz. Ortak sohbete kendi penceresinden ya da /bk ile yazılır.",
	BTN_CREATE = "Yeni ortak sohbet oluştur",
	BTN_HAVE_KEY = "Anahtarla katıl",
	CREATE_TITLE = "Yeni ortak sohbet",
	CREATE_OWN = "Senin guildin",
	CREATE_OTHERS = "Katılacak diğer guildler (oyundaki adıyla)",
	CREATE_ADD = "+ Bir guild daha",
	CREATE_NAME_HINT = "Guild adı",
	CREATE_TAG_INFO = "Kısa etiket sohbette guildin adı olarak görünür, ör. [CS]. Renk kutusuna tıklayıp o guildin mesaj rengini seçebilirsin.",
	CREATE_BUTTON = "Oluştur ve anahtarı al",
	BACK = "Geri",
	JOIN_TITLE = "Anahtarla katıl",
	JOIN_HELP = "Sana verilen anahtarı aşağıya yapıştır (Ctrl+V).",
	JOIN_BUTTON = "Katıl",
	STATUS_CONNECTED = "Bağlı",
	STATUS_CONNECTING = "Bağlanıyor...",
	LINKED_KEY = "Anahtar",
	COPY = "Kopyala",
	COPY_HINT = "Seçildi. Ctrl+C ile kopyala.",
	KEY_SHARE_HINT = "Anahtarı bağlı guildlerdeki oyunculara ver; onlar \"Anahtarla katıl\" ile girer.",
	OPEN_CHAT = "Sohbeti aç",
	HOW_IT_WORKS = "Nasıl çalışır?",
	TO_TAB = "Sekmeye taşı",
	TO_POPOUT = "Pencereye taşı",
	TAB_CLOSED = "Ortak sohbet sekmesi kapatıldı; sohbet ayrı pencereye taşındı.",
	TAB_FAILED = "Yeni sohbet sekmesi açılamadı (sohbet penceresi sınırı dolmuş olabilir). Ortak sohbet ayrı pencerede kalıyor.",
	MINI_LINKED = "Ortak sohbet",
	MINI_CONNECTING = "Bağlanıyor",
	MINI_NONE = "GuildCircle: bağlı değil",
	MINI_TIP_LEFT = "Tık: GuildCircle penceresi",
	MINI_TIP_RIGHT = "Sağ tık: sohbet",
	MINI_TIP_DRAG = "Sürükle: taşı",
	OPT_MINI = "Küçük durum kutusunu göster",
	SETTINGS = "Ayarlar",
	LEAVE_BTN = "Sohbetten ayrıl",
	LEAVE_TITLE = "Ortak sohbetten ayrıl",
	LEAVE_YES = "Evet, ayrıl",
	CANCEL = "Vazgeç",
	NOT_MEMBER_WARN = "Guildin bu ortak sohbette yok; yazdıkların diğerlerine görünmez.",
	WELCOME_CHAT = "Kuruldu. Pencere için minimap düğmesine tıkla ya da /gc yaz.",
	MINIMAP_TIP_LEFT = "Sol tık: sohbet",
	MINIMAP_TIP_RIGHT = "Sağ tık: GuildCircle penceresi",
	MINIMAP_TIP_SHIFT = "Shift+tık: üyeler",

	-- Üyeler penceresi
	MEMBERS = "Üyeler",
	MEMBERS_OFFLINE = "Çevrimdışı üyeleri de göster",
	OFFLINE = "Çevrimdışı",
	MEMBERS_LOADING = "Çevrimdışı üyeler geliyor: %s",
	MEMBERS_ALL = "Hepsi",
	MEMBERS_SEARCH = "İsim ara",
	COL_GUILD = "Guild",
	COL_NAME = "Ad",
	COL_LEVEL = "Seviye",
	COL_RANK = "Rütbe",
	COL_ZONE = "Bölge",
	MEMBERS_HINT = "Fısıldamak için isme tıkla. Diğer guildler yaklaşık dakikada bir yenilenir.",
	MEMBERS_WAITING = "Üye listesi bekleniyor: %s",
	MEMBERS_NO_ANSWER = "Şu an bilgi alınamıyor: %s. O guildden güncel GuildCircle kullanan biri çevrimiçi olmalı.",
	MEMBERS_EMPTY = "Gösterilecek kimse yok.",
	MEMBERS_OLD = "Son bilinen liste, yenileniyor: %s.",
	MEMBERS_OLD_NONE = "Son bilinen liste: %s. O guildden GuildCircle kullanan biri çevrimiçi olunca yenilenir.",
	MEMBERS_OLD_TICK = "Görmek için kutuyu işaretle.",
	AGE_NOW = "az önce",
	AGE_MIN = "%d dk önce",
	AGE_HOUR = "%d saat önce",
	AGE_DAY = "%d gün önce",

	-- Durum
	STATUS_HEADER = "Durum",
	STATUS_TRANSPORT = "Taşıma: %s (kanal %s, no %d, %s)",
	STATUS_READY = "bağlı",
	STATUS_NOT_READY = "bağlı değil",
	STATUS_QUEUE = "Kuyruk: %d mesaj, son gönderim sonucu: %s",
	STATUS_GUILDS = "Bağlı guildler:",
	STATUS_ROSTER_OWN = "kendi guildin, %d üye",
	STATUS_ROSTER_KNOWN = "%d üye bilgisi alındı",
	STATUS_ROSTER_WAIT = "üye listesi bekleniyor",
	STATUS_PUBLISHER = "Üye listesi yayıncısı (%s): %s",
	STATUS_ME = "Ben: %s, guild etiketi: %s",
	STATUS_TESTMODE = "Test modu açık (gerçek kanal kapalı).",
	NONE = "yok",

	-- Test
	TEST_ON = "Test modu açık: gerçek kanaldan çıkıldı, mesajlar yerel döngüden geçer. Kapatmak için /gc test off.",
	TEST_OFF = "Test modu kapandı.",
	FLOOD_DONE = "%d sahte mesaj işlendi: %.1f ms (mesaj başına %.3f ms).",

	-- Ayarlar
	OPT_DISPLAY = "Görüntüleme modu",
	OPT_MODE_TAB = "Sohbet sekmesi",
	OPT_MODE_POPOUT = "Ayrı pencere",
	OPT_TAB_PICK = "Sekme: %s",
	OPT_TAB_NEW = "Yeni \"GuildCircle\" sekmesi aç",
	OPT_COLOR = "Renk seçilmemiş guildlerin mesaj rengi",
	ROLE_LEADER = "Lider",
	ROLE_OFFICER = "Officer",
	OPT_FULLNAME = "İsimleri soyadıyla göster",
	OPT_LINK = "Ortak sohbet",
	OPT_LINK_NONE = "Bağlı değil",
	OPT_OPEN_MAIN = "GuildCircle penceresini aç",
	OPT_SHOW_WINDOW = "Pencereyi aç/kapat",
	OPT_MINIMAP = "Minimap düğmesini göster",
	OPT_LANGUAGE = "Dil",
	OPT_CREDIT = "GuildCircle %s, yapımcı: |cffffd100%s|r",
	CONFIRM_LEAVE = "Ortak sohbetten ayrılırsan mesajları artık görmez ve yazamazsın. Tekrar katılmak için anahtar gerekir; ayrılmadan önce kopyalamak isteyebilirsin.",

	HELP = {
		"/bk <mesaj> ya da /gcc <mesaj>  ortak sohbete yaz",
		"/gc  GuildCircle penceresi (ortak sohbet, anahtar)",
		"/gc sohbet  ortak sohbet penceresi",
		"/gc üyeler  bağlı guildlerin üyeleri",
		"/gc status  durum",
		"/gc ayarlar  ayarlar paneli",
		"/gc test on||off, /gc fake [metin], /gc fakeflood [adet]  tek başına test",
	},
}

-- Dil değişimini onaylatan metin her iki dilde birden (hangi dil seçilirse seçilsin okunur).
local SHARED = {
	LANG_RELOAD = "Reload the interface to apply. / Uygulamak için arayüzü yeniden yükle.",
	LANG_RELOAD_YES = "Reload / Yeniden yükle",
}

local LOCALES = { en = EN, tr = TR }
local L = {}
ns.L = L

-- "auto": oyun istemcisi Türkçe ise Türkçe, değilse İngilizce.
function ns.DetectLanguage()
	return (GetLocale and GetLocale() == "trTR") and "tr" or "en"
end

function ns.ApplyLanguage(code)
	if code ~= "tr" and code ~= "en" then code = ns.DetectLanguage() end
	for k in pairs(L) do L[k] = nil end
	for k, v in pairs(EN) do L[k] = v end
	if code ~= "en" then
		for k, v in pairs(LOCALES[code]) do L[k] = v end
	end
	for k, v in pairs(SHARED) do L[k] = v end
	ns.language = code
end

ns.ApplyLanguage("auto")
setmetatable(L, { __index = function(_, k) return k end })
