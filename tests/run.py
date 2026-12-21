"""GuildCircle senaryo testleri: birden çok istemci, sahte kanal ağı, sanal saat.

Çalıştırma:  python run.py            (hepsi)
             python run.py roster     (adında 'roster' geçen senaryolar)
"""
import os
import re
import sys
import traceback

import lupa.lua51 as lupa

HERE = os.path.dirname(os.path.abspath(__file__))
ADDON = os.path.join(HERE, "..", "GuildCircle")


def b(s):
    return s.encode("utf-8") if isinstance(s, str) else s


def toc_files():
    files = []
    with open(os.path.join(ADDON, "GuildCircle.toc"), encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if line and not line.startswith("#"):
                files.append(line)
    return files


class Net:
    def __init__(self):
        self.now = 0.0
        self.clients = []
        self.channels = {}      # ad -> {"pwd": .., "members": set(client)}
        self.events = []        # (zaman, fn)
        self.lockdown_until = -1
        self.sent = []          # (gönderen, prefix, yük)

    def at(self, delay, fn):
        self.events.append((self.now + delay, fn))

    def run(self, seconds, step=0.05):
        end = self.now + seconds
        while self.now < end - 1e-9:
            self.now += step
            due = [e for e in self.events if e[0] <= self.now]
            self.events = [e for e in self.events if e[0] > self.now]
            for _, fn in sorted(due, key=lambda e: e[0]):
                fn()
            for c in self.clients:
                c.g.RunTimers()
                c.g.RunOnUpdate(step)


class Client:
    def __init__(self, net, name, surname, guild, roster, realm="Realm1", class_id=1, ts=None, locale="trTR"):
        self.net = net
        self.name, self.surname = name, surname
        self.full = f"{name} {surname}"
        self.buckets = {}
        self.chan_no = {}
        L = lupa.LuaRuntime(encoding=None, unpack_returned_tuples=True)
        self.L = L
        g = L.globals()
        self.g = g
        cfg = L.table_from({
            b"name": b(name), b"surname": b(surname), b"realm": b(realm), b"classID": class_id,
            b"guild": b(guild) if guild else None,
            b"roster": L.table_from([L.table_from([b(n), True]) for n in roster]),
            b"rosterLoaded": False, b"ts": b(ts) if ts else None, b"locale": b(locale),
        })
        g.CFG = cfg
        g.PY = L.table_from({
            b"now": lambda: net.now,
            b"send": self.send,
            b"join": self.join,
            b"leave": self.leave,
            b"chan": self.chan,
            b"after": self.after,
        })
        L.execute(open(os.path.join(HERE, "stubs.lua"), "rb").read())
        g.LoadAddon(b(ADDON.replace("\\", "/")), L.table_from([b(f) for f in toc_files()]))
        net.clients.append(self)
        g.Fire(b"ADDON_LOADED", b"GuildCircle")
        g.Fire(b"PLAYER_LOGIN")
        g.Fire(b"PLAYER_ENTERING_WORLD", True, False)

    # --- Python köprüsü (Lua çağırır) ---
    def after(self, delay, what):
        if what == b"roster":
            def fire():
                self.g.CFG.rosterLoaded = True
                self.g.Fire(b"GUILD_ROSTER_UPDATE")
            self.net.at(delay, fire)

    def join(self, name, pwd):
        ch = self.net.channels.get(name)
        if ch and ch["pwd"] != pwd:
            self.net.at(0.3, lambda: self.g.Fire(b"CHAT_MSG_CHANNEL_NOTICE_USER", b"WRONG_PASSWORD", b"", b"", b"5. " + name, b"", b"", 0, 0, name))
            return
        if not ch:
            ch = {"pwd": pwd, "members": set()}
            self.net.channels[name] = ch
        def done():
            ch["members"].add(self)
            self.chan_no[name] = 5
            self.g.Fire(b"CHAT_MSG_CHANNEL_NOTICE", b"YOU_CHANGED", b"", b"", b"5. " + name, b"", b"", 0, 5, name)
        self.net.at(0.5, done)

    def leave(self, name):
        ch = self.net.channels.get(name)
        if ch:
            ch["members"].discard(self)
        self.chan_no.pop(name, None)

    def chan(self, name):
        return self.chan_no.get(name, 0)

    def send(self, prefix, msg, chat_type, target):
        if chat_type != b"CHANNEL":
            return 4
        name = next((n for n, no in self.chan_no.items() if no == target), None)
        if not name:
            return 7
        if len(msg) > 255:
            return 2
        if self.net.now < self.net.lockdown_until:
            return 11
        tokens, stamp = self.buckets.get(prefix, (10.0, self.net.now))
        tokens = min(10.0, tokens + (self.net.now - stamp))
        if tokens < 1:
            self.buckets[prefix] = (tokens, self.net.now)
            return 3
        self.buckets[prefix] = (tokens - 1, self.net.now)
        self.net.sent.append((self, prefix, msg))
        sender = b(self.full)
        for m in list(self.net.channels[name]["members"]):
            def deliver(m=m):
                no = m.chan_no.get(name, 0)
                if no:
                    m.g.Fire(b"CHAT_MSG_ADDON", prefix, msg, b"CHANNEL", sender, b"", 0, no, name, 0)
            self.net.at(0.05, deliver)
        return 0

    # --- Test yardımcıları ---
    def slash(self, cmd, msg=""):
        self.g.SlashCmdList[b(cmd)](b(msg))

    @property
    def ns(self):
        return self.g.NS

    def popout_lines(self):
        f = self.g.GuildCirclePopOut
        if f is None:
            return []
        return [l.decode("utf-8", "replace") for l in f.smf.lines.values()]

    def prints(self):
        return [l.decode("utf-8", "replace") for l in self.g.ChatFrame1.lines.values()]

    def lua(self, code):
        return self.L.eval(b(code))


def roster_of(*names):
    return [f"{n}-Realm1" for n in names]


ALFA = roster_of("Ali Kaya", "Ayse Demir", "Ahmet Yilmaz")
BETA = roster_of("Berk Can", "Banu Er")


def setup_pair(net):
    """Ali (Alfa) bağlantıyı kurar, Berk (Beta) anahtarla katılır."""
    ali = Client(net, "Ali", "Kaya", "Alfa", ALFA)
    berk = Client(net, "Berk", "Can", "Beta", BETA)
    net.run(6)
    key = ali.L.eval(b'NS.Link.CreateFromText("Alfa=AL\\nBeta=BE")')
    assert key[:8] == b"GCLINK1:", key
    ok = ali.L.eval(b"NS.SetLinkString")(key)
    assert ok, "ali link"
    ok = berk.L.eval(b"NS.SetLinkString")(key)
    assert ok, "berk link"
    net.run(40)
    return ali, berk, key


# ---------------------------------------------------------------- senaryolar

def test_normalize(net):
    c = Client(net, "Aren", "Vale", "Alfa", ALFA)
    nn = c.L.eval(b"NS.NormalizeName")
    assert nn(b"Aren Vale") == (b"Aren", b"Aren Vale")
    assert nn(b"Aren Vale-Realm1") == (b"Aren", b"Aren Vale")
    assert nn(b"Aren") == (b"Aren", b"Aren")
    assert nn(b"Aren Vale-OtherRealm") == (b"Aren-OtherRealm", b"Aren Vale-OtherRealm")
    assert nn(b"") is None
    assert c.ns.myKey == b"Aren"


def test_link_errors(net):
    c = Client(net, "Ali", "Kaya", "Alfa", ALFA)
    dec = c.L.eval(b"NS.Link.Decode")
    L = c.g.NS.L
    key = c.L.eval(b'NS.Link.CreateFromText("Alfa=AL\\nBeta Guild=BE")')
    link = dec(key)
    assert link.guilds[2].name == b"Beta Guild" and link.channel.startswith(b"gc") and len(link.channel) == 10
    # boşluk ve satır sonu ile yapıştırma çalışır
    assert dec(b"  " + key[:20] + b"\n" + key[20:] + b" ") is not None
    assert dec(b"merhaba")[1] == L.LINK_NOT_KEY
    assert dec(b"GCLINK2:abcd")[1] == L.LINK_NEWER
    assert dec(b"GCLINK0:abcd")[1] == L.LINK_OLDER
    assert dec(key[:-6])[1] == L.LINK_CORRUPT
    bad = bytearray(key); bad[15] = ord("A") if bad[15] != ord("A") else ord("B")
    assert dec(bytes(bad))[1] == L.LINK_CORRUPT
    assert dec(b"")[1] == L.LINK_EMPTY
    mk = c.L.eval(b"NS.Link.CreateFromText")
    assert mk(b"Alfa=AL\nBeta=AL")[1] == L.LINK_BAD_GUILDS       # tekrar eden etiket
    assert mk(b"Alfa=")[1] == L.LINK_BAD_GUILDS
    assert mk(b"Alfa=COKUZUNETIKET")[1] == L.LINK_BAD_GUILDS
    assert mk(b"\xc3\x87ift Ay=\xc3\x87A") is not None              # Türkçe ad/etiket


def test_chat_between_guilds(net):
    ali, berk, _ = setup_pair(net)
    assert berk.L.eval(b'NS.Roster.KnownCount("AL")') == 3, "berk Alfa listesini almadı"
    assert ali.L.eval(b'NS.Roster.KnownCount("BE")') == 2, "ali Beta listesini almadı"
    ali.slash("GUILDCIRCLECHAT", "Merhaba ğüşıöç İĞŞ")
    net.run(1)
    bl = berk.popout_lines()
    al = ali.popout_lines()
    assert any("Merhaba ğüşıöç İĞŞ" in l and "[AL]" in l and "|Hplayer:Ali Kaya|h[Ali Kaya]|h" in l for l in bl), bl
    assert sum("Merhaba" in l for l in al) == 1, ("kendi mesajı bir kez görünmeli", al)
    # tam ad ayarı
    berk.g.NS.db.fullNames = False
    berk.g.NS.Signal(b"SETTINGS_CHANGED")
    assert any("[Ali]" in l for l in berk.popout_lines())


def test_rate_limit_and_reopen(net):
    ali, berk, _ = setup_pair(net)
    ali.slash("GUILDCIRCLECHAT", "bir")
    ali.slash("GUILDCIRCLECHAT", "iki")
    net.run(0.2)
    assert any("saniyede en fazla" in p for p in ali.prints())
    assert ali.g.OPENED_CHAT == b"/gcc iki"
    net.run(1.5)
    ali.slash("GUILDCIRCLECHAT", "üç")
    net.run(1)
    assert [l for l in berk.popout_lines() if "bir" in l or "üç" in l].__len__() == 2


def test_long_message_chunks(net):
    ali, berk, _ = setup_pair(net)
    text = "ç" * 120 + "son"          # 243 bayt metin + başlık > 255: iki parça
    before = len(net.sent)
    ali.slash("GUILDCIRCLECHAT", text)
    net.run(1)
    frames = [m for (_, p, m) in net.sent[before:] if p == b"GCircle"]
    assert len(frames) == 2 and all(len(f) <= 255 for f in frames), frames
    assert any(text in l for l in berk.popout_lines())


def test_outsider_dropped(net):
    ali, berk, key = setup_pair(net)
    # Gamma guildinden biri anahtarı ele geçirmiş: mesajı kimsede görünmemeli
    gamze = Client(net, "Gamze", "Ok", "Gamma", roster_of("Gamze Ok"))
    net.run(6)
    gamze.g.NS.db.linkString = key
    gamze.g.NS.ActivateLink()
    net.run(3)
    # kendi etiketi yok: SendChat reddeder; elle sahte AL etiketiyle gönderelim
    gamze.L.eval(b'NS.SendBody(NS.PREFIX_CHAT, "M|x1|AL|1|sahte mesaj")')
    net.run(1)
    assert not any("sahte mesaj" in l for l in berk.popout_lines() + ali.popout_lines())


def test_fake_roster_rejected(net):
    ali, berk, key = setup_pair(net)
    gamze = Client(net, "Gamze", "Ok", "Gamma", roster_of("Gamze Ok"))
    net.run(6)
    gamze.g.NS.db.linkString = key
    gamze.g.NS.ActivateLink()
    net.run(3)
    # Alfa listesini kendini ekleyerek değiştirmeye çalışır: berk eski listede olmayanı kabul etmemeli
    names = "Ahmet,Ali,Ayse,Gamze"
    h = gamze.L.eval(b'NS.Hash')(b(names)).decode()
    gamze.L.eval(b(f'NS.SendBody(NS.PREFIX_SYNC, "R|AL|{h}|{names}")'))
    net.run(1)
    assert berk.L.eval(b'NS.Roster.IsMember("AL", "Gamze")') is False


def test_ignore(net):
    ali, berk, _ = setup_pair(net)
    berk.g.CFG.ignored = berk.L.table_from({b"Ali": True})
    ali.slash("GUILDCIRCLECHAT", "beni görme")
    net.run(1)
    assert not any("beni görme" in l for l in berk.popout_lines())


def test_queue_throttle_and_lockdown(net):
    ali, berk, _ = setup_pair(net)
    net.run(15)          # kovalar dolsun
    send = ali.L.eval(b"NS.SendBody")
    before_prints = len(ali.prints())
    net.lockdown_until = net.now + 8
    for i in range(35):
        send(b"GCircle", b(f"M|q{i}|AL|1|kuyruk {i}"))
    assert ali.L.eval(b"NS.transport:QueueLength()") == 35
    warn = [p for p in ali.prints()[before_prints:] if "kuyruğu uzadı" in p]
    assert len(warn) == 1, warn
    net.run(7)
    assert ali.L.eval(b"NS.transport:QueueLength()") == 35, "kilitliyken hiçbir şey gitmemeli"
    assert not any("kuyruk" in l for l in berk.popout_lines())
    net.run(60)
    got = [l for l in berk.popout_lines() if "kuyruk" in l]
    assert len(got) == 35, len(got)
    order = [int(re.search(r"kuyruk (\d+)", l).group(1)) for l in got]
    assert order == sorted(order), order
    assert ali.L.eval(b"NS.transport:QueueLength()") == 0
    assert ali.g.CountOnUpdate() == 0, "kuyruk boşken OnUpdate kalmamalı"
    extra = [p for p in ali.prints()[before_prints:] if "kuyruğu" in p]
    assert len(extra) == 1, "uyarı bir kez"


def test_server_throttle_no_loss(net):
    ali, berk, _ = setup_pair(net)
    net.run(15)
    # Sunucu kovası istemcininkinden küçük olsun: AddonMessageThrottle dönse de kayıp olmamalı
    ali.buckets[b"GCircle"] = (2.0, net.now)
    send = ali.L.eval(b"NS.SendBody")
    for i in range(12):
        send(b"GCircle", b(f"M|t{i}|AL|1|tekrar {i}"))
    net.run(40)
    got = [l for l in berk.popout_lines() if "tekrar" in l]
    assert len(got) == 12, len(got)


def test_channel_filter(net):
    ali, berk, _ = setup_pair(net)
    ch = ali.g.NS.link.channel
    filt = ali.g.FILTERS[b"CHAT_MSG_CHANNEL_NOTICE"][1]
    assert filt(None, b"CHAT_MSG_CHANNEL_NOTICE", b"YOU_CHANGED", b"", b"", b"5. " + ch, b"", b"", 0, 5, ch) is True
    assert filt(None, b"CHAT_MSG_CHANNEL_NOTICE", b"YOU_LEFT", b"", b"", b"5. " + ch, b"", b"", 0, 5, b"") is True
    assert filt(None, b"CHAT_MSG_CHANNEL_NOTICE", b"YOU_CHANGED", b"", b"", b"2. Trade", b"", b"", 0, 2, b"Trade") is False
    f2 = ali.g.FILTERS[b"CHAT_MSG_CHANNEL"][1]
    assert f2(None, b"CHAT_MSG_CHANNEL", b"selam", b"X", b"", b"5. " + ch, b"", b"", 0, 5, ch) is True
    assert f2(None, b"CHAT_MSG_CHANNEL", b"selam", b"X", b"", b"1. General", b"", b"", 0, 1, b"General") is False
    # kanal bütün pencerelerden gizlendi
    assert all((ali.g[b"ChatFrame%d" % i].removed or 0) >= 1 for i in (1, 2, 3))


def test_publisher_single(net):
    ali, berk, key = setup_pair(net)
    # Ayse (Alfa, alfabetik olarak Ali'den sonra) gelir: yayıncı Ali kalır
    ayse = Client(net, "Ayse", "Demir", "Alfa", ALFA)
    net.run(6)
    ayse.g.NS.SetLinkString(key)
    net.run(10)
    assert ayse.L.eval(b"NS.Roster.Publisher()") == b"Ali"
    assert ali.L.eval(b"NS.Roster.Publisher()") == b"Ali"
    # Alfa'ya yeni üye: yalnız yayıncı (Ali) R yayınlar
    for c in (ali, ayse):
        r = c.g.CFG.roster
        r[len(r) + 1] = c.L.table_from([b"Aras Yeni-Realm1", True])
        c.g.Fire(b"GUILD_ROSTER_UPDATE")
    before = len(net.sent)
    net.run(40)
    rs = [(c.name, m) for (c, p, m) in net.sent[before:] if p == b"GCircleS" and (m[:5] in (b"v1|R|", b"v1|D|") or b"|C|" in m[:5])]
    senders = {n for n, _ in rs}
    assert senders == {"Ali"}, senders
    assert berk.L.eval(b'NS.Roster.KnownCount("AL")') == 4


def test_publisher_handover(net):
    ali, berk, key = setup_pair(net)
    ahmet = Client(net, "Ahmet", "Yilmaz", "Alfa", ALFA)     # "Ahmet" < "Ali"
    net.run(6)
    ahmet.g.NS.SetLinkString(key)
    net.run(10)
    assert ali.L.eval(b"NS.Roster.Publisher()") == b"Ahmet"
    assert ahmet.L.eval(b"NS.Roster.Publisher()") == b"Ahmet"
    # Ahmet oyundan çıkar: Ali devralır
    ahmet.leave(ahmet.g.NS.link.channel)
    ali.g.Fire(b"CHAT_MSG_SYSTEM", b"Ahmet Yilmaz has gone offline.")
    assert ali.L.eval(b"NS.Roster.Publisher()") == b"Ali"


def test_pending_until_roster(net):
    ali = Client(net, "Ali", "Kaya", "Alfa", ALFA)
    berk = Client(net, "Berk", "Can", "Beta", BETA)
    net.run(6)
    key = ali.L.eval(b'NS.Link.CreateFromText("Alfa=AL\\nBeta=BE")')
    ali.L.eval(b"NS.SetLinkString")(key)
    net.run(3)
    # Berk katılır katılmaz Ali yazar: Berk listeyi almadan mesaj gelir, liste gelince gösterilir
    berk.L.eval(b"NS.SetLinkString")(key)
    net.run(0.7)
    ali.slash("GUILDCIRCLECHAT", "erken mesaj")
    net.run(0.3)
    net.run(40)
    assert any("erken mesaj" in l for l in berk.popout_lines()), berk.popout_lines()


def test_testmode_flood(net):
    c = Client(net, "Aren", "Vale", "Alfa", ALFA)
    net.run(6)
    c.slash("GUILDCIRCLE", "fakeflood 600")
    net.run(1)
    lines = c.popout_lines()
    assert len(lines) == 200, len(lines)
    assert c.L.eval(b"NS.HistoryCount()") == 200
    assert any("|Hitem:2589" in l for l in lines)
    assert not any(re.search(r"(?<!\|)\|TInterface", l) for l in lines), "doku kaçırılmalı"
    assert any("||TInterface" in l for l in lines)
    assert any("long message split test" in l for l in lines)
    c.slash("GUILDCIRCLECHAT", "döngü testi")
    net.run(1)
    assert sum("döngü testi" in l for l in c.popout_lines()) == 1
    c.slash("GUILDCIRCLE", "test off")
    net.run(1)
    assert c.g.NS.transport is None


def test_tab_mode(net):
    ali, berk, _ = setup_pair(net)
    berk.L.eval(b'NS.Display.SetMode("tab")')
    ali.slash("GUILDCIRCLECHAT", "sekmeye")
    net.run(1.5)
    ali.slash("GUILDCIRCLECHAT", "sekmeye iki")
    net.run(1)
    lines = [l.decode() for l in berk.g.ChatFrame3.lines.values()]
    assert any("sekmeye iki" in l for l in lines), lines
    assert berk.g.OPENED_WINDOWS == 1, "sekme bir kez açılmalı"


def test_timestamp(net):
    ali = Client(net, "Ali", "Kaya", "Alfa", ALFA, ts="%H:%M ")
    berk = Client(net, "Berk", "Can", "Beta", BETA)
    net.run(6)
    key = ali.L.eval(b'NS.Link.CreateFromText("Alfa=AL\\nBeta=BE")')
    ali.L.eval(b"NS.SetLinkString")(key)
    berk.L.eval(b"NS.SetLinkString")(key)
    net.run(40)
    berk.slash("GUILDCIRCLECHAT", "saat")
    net.run(1)
    assert any(re.match(r"\d\d:\d\d \[BE\]", l) for l in ali.popout_lines()), ali.popout_lines()


def test_leave(net):
    ali, berk, _ = setup_pair(net)
    ch = ali.g.NS.link.channel
    ali.slash("GUILDCIRCLE", "leave")
    click(_view(ali, "leave").yes)
    assert ali.g.NS.db.linkString is None
    assert ali not in net.channels[ch]["members"]


def test_sanitize(net):
    c = Client(net, "Aren", "Vale", "Alfa", ALFA)
    s = c.L.eval(b"NS.Sanitize")
    assert s(b"a|nb") == b"a||nb"
    assert s(b"a||b") == b"a||b"
    assert s(b"son|") == b"son||"
    assert s(b"|cffff0000kirmizi|r") == b"|cffff0000kirmizi|r"
    assert s(b"|Hitem:1|h[x]|h") == b"|Hitem:1|h[x]|h"
    assert s(b"|Hurl:http|h[x]|h") == b"||Hurl:http|h[x]|h"
    assert s(b"a\nb") == b"ab"


def test_big_roster(net):
    big = roster_of("Ali Kaya", *[f"Uye{i:04d} Soyadi" for i in range(1000)])
    ali = Client(net, "Ali", "Kaya", "Alfa", big)
    berk = Client(net, "Berk", "Can", "Beta", BETA)
    net.run(6)
    key = ali.L.eval(b'NS.Link.CreateFromText("Alfa=AL\\nBeta=BE")')
    ali.L.eval(b"NS.SetLinkString")(key)
    berk.L.eval(b"NS.SetLinkString")(key)
    t0 = net.now
    while berk.L.eval(b'NS.Roster.KnownCount("AL")') is None and net.now - t0 < 120:
        net.run(1)
    took = net.now - t0
    assert berk.L.eval(b'NS.Roster.KnownCount("AL")') == 1001
    print(f"      1001 kisilik liste {took:.0f} sn'de ulasti")
    # liste yayini surerken sohbet gecikmemeli (ayri prefix/kova)
    ali.slash("GUILDCIRCLECHAT", "liste sirasinda")
    net.run(1)
    assert any("liste sirasinda" in l for l in berk.popout_lines())


def test_roster_diff(net):
    big = roster_of("Ali Kaya", *[f"Uye{i:04d} Soyadi" for i in range(300)])
    ali = Client(net, "Ali", "Kaya", "Alfa", big)
    berk = Client(net, "Berk", "Can", "Beta", BETA)
    net.run(6)
    key = ali.L.eval(b'NS.Link.CreateFromText("Alfa=AL\\nBeta=BE")')
    ali.L.eval(b"NS.SetLinkString")(key)
    berk.L.eval(b"NS.SetLinkString")(key)
    net.run(90)
    assert berk.L.eval(b'NS.Roster.KnownCount("AL")') == 301
    # Biri girer, biri çıkar: yalnız küçük bir fark gitmeli, tam liste değil
    r = ali.g.CFG.roster
    r[len(r) + 1] = ali.L.table_from([b"Yeni Gelen-Realm1", True])
    ali.L.execute(b"table.remove(CFG.roster, 2)")       # Uye0000 ayrılır
    before, prints = len(net.sent), len(ali.prints())
    ali.g.Fire(b"GUILD_ROSTER_UPDATE")
    net.run(10)
    sync = [m for (c, p, m) in net.sent[before:] if c is ali and p == b"GCircleS"]
    assert len(sync) == 1 and sync[0].startswith(b"v1|D|"), sync
    assert b"+Yeni" in sync[0] and b"-Uye0000" in sync[0], sync[0]
    assert berk.L.eval(b'NS.Roster.KnownCount("AL")') == 301
    assert berk.L.eval(b'NS.Roster.IsMember("AL", "Yeni")') is True
    assert berk.L.eval(b'NS.Roster.IsMember("AL", "Uye0000")') is False
    assert not any("kuyru" in p for p in ali.prints()[prints:])
    # Eski listeyi tutmayan alıcı farkı uygulamaz, tam listeyi ister
    berk.L.execute(b'NS.Roster._Forget("AL")')
    r[len(r) + 1] = ali.L.table_from([b"Ikinci Gelen-Realm1", True])
    ali.g.Fire(b"GUILD_ROSTER_UPDATE")
    net.run(90)
    assert berk.L.eval(b'NS.Roster.KnownCount("AL")') == 302
    assert berk.L.eval(b'NS.Roster.IsMember("AL", "Ikinci")') is True
    # Çok kişi birden değişirse tam liste gider
    for i in range(30):
        r[len(r) + 1] = ali.L.table_from([b(f"Toplu{i:02d} Kisi-Realm1"), True])
    before = len(net.sent)
    ali.g.Fire(b"GUILD_ROSTER_UPDATE")
    net.run(90)
    kinds = {m[:5] for (c, p, m) in net.sent[before:] if c is ali and p == b"GCircleS"}
    assert b"v1|D|" not in kinds, kinds
    assert berk.L.eval(b'NS.Roster.KnownCount("AL")') == 332


def test_sync_queue_quiet(net):
    ali, berk, _ = setup_pair(net)
    net.run(15)
    before = len(ali.prints())
    for i in range(60):
        ali.L.eval(b"NS.SendBody")(b"GCircleS", b(f"Q|BE|x{i}"))
    assert ali.L.eval(b"NS.transport:QueueLength()") > 40
    assert not any("kuyru" in p for p in ali.prints()[before:]), "liste trafiği uyarı vermemeli"


def test_no_wait_for_big_roster(net):
    """Küçük guildden giren, büyük guildin listesi gelmeden de mesajları hemen görür."""
    big = roster_of("Ali Kaya", *[f"Uye{i:04d} Soyadi" for i in range(900)])
    ali = Client(net, "Ali", "Kaya", "Alfa", big)
    banu = Client(net, "Banu", "Er", "Beta", BETA)
    berk = Client(net, "Berk", "Can", "Beta", BETA)
    net.run(6)
    key = ali.L.eval(b'NS.Link.CreateFromText("Alfa=AL\\nBeta=BE")')
    ali.L.eval(b"NS.SetLinkString")(key)
    net.run(5)
    banu.L.eval(b"NS.SetLinkString")(key)
    net.run(27)
    berk.L.eval(b"NS.SetLinkString")(key)
    net.run(2)
    assert berk.L.eval(b'NS.Roster.KnownCount("AL")') is None
    ali.slash("GUILDCIRCLECHAT", "bekletme")
    net.run(1)
    assert sum("bekletme" in l for l in berk.popout_lines()) == 1
    net.run(90)
    assert berk.L.eval(b'NS.Roster.KnownCount("AL")') == 901
    assert sum("bekletme" in l for l in berk.popout_lines()) == 1, "liste gelince yinelenmemeli"


def test_new_member_message_kept(net):
    """Guilde yeni girenin mesajı, liste güncellenince gösterilir; hiç eklenmeyeninki gösterilmez."""
    ali, berk, _ = setup_pair(net)
    berk.L.eval(b"NS.OnPayload")(b"GCircle", b"v1|M|n1|AL|1|yeni uye", b"Yeni Gelen")
    berk.L.eval(b"NS.OnPayload")(b"GCircle", b"v1|M|n2|AL|1|yabanci", b"Yabanci Biri")
    assert not any("yeni uye" in l for l in berk.popout_lines())
    r = ali.g.CFG.roster
    r[len(r) + 1] = ali.L.table_from([b"Yeni Gelen-Realm1", True])
    ali.g.Fire(b"GUILD_ROSTER_UPDATE")
    net.run(10)
    assert any("yeni uye" in l for l in berk.popout_lines())
    assert not any("yabanci" in l for l in berk.popout_lines())


def test_tab_flash_and_spacing(net):
    ali, berk, _ = setup_pair(net)
    assert berk.g.GuildCirclePopOut.smf.spacing == 4
    click(berk.g.GuildCirclePopOut.toTab)
    flashing = lambda: berk.lua("FLASHING[ChatFrame3] == true")
    ali.slash("GUILDCIRCLECHAT", "sekme acik")
    net.run(1.5)
    assert not flashing(), "sekme açıkken parlamamalı"
    assert berk.g.ChatFrame3.spacing == 4
    berk.lua("ClickTab(ChatFrame1)")
    berk.slash("GUILDCIRCLECHAT", "kendi mesajim")
    net.run(1.5)
    assert not flashing(), "kendi mesajımız parlatmamalı"
    ali.slash("GUILDCIRCLECHAT", "baska sekmede")
    net.run(1.5)
    assert flashing()
    berk.lua("ClickTab(ChatFrame3)")
    assert not flashing()
    # sekme kapanınca Blizzard penceresinin aralığı eski hâline döner
    berk.lua("FCF_Close(ChatFrame3)")
    assert berk.g.ChatFrame3.spacing == 0


def test_tab_glow_with_skinned_tabs(net):
    """EllesmereUI Chat gibi Blizzard sekmelerini gizleyen addonlarda kendi parlamamız çıkar."""
    ali, berk, _ = setup_pair(net)
    berk.L.execute(b"ELLESMERE = true; GeneralDockManager = { GetAlpha = function() return 0 end }")
    click(berk.g.GuildCirclePopOut.toTab)
    glowing = lambda: berk.lua("NS.Tab._Glowing()")
    ali.slash("GUILDCIRCLECHAT", "acikken")
    net.run(1.5)
    assert not glowing()
    berk.lua("ClickTab(ChatFrame1)")
    ali.slash("GUILDCIRCLECHAT", "kapaliyken")
    net.run(1.5)
    assert glowing() and not berk.lua("FLASHING[ChatFrame3] == true")
    berk.lua("ClickTab(ChatFrame3)")
    net.run(0.2)
    assert not glowing()
    assert berk.g.CountOnUpdate() == 0
    assert berk.lua("ChatFrame3:GetSpacing()") == 0, "Ellesmere varken asıl pencerenin aralığına dokunma"


def test_history_cleared_on_leave(net):
    for tab in (False, True):
        net = Net()
        ali, berk, key = setup_pair(net)
        if tab:
            click(berk.g.GuildCirclePopOut.toTab)
        ali.slash("GUILDCIRCLECHAT", "eski mesaj")
        net.run(1.5)
        lines = lambda: list((berk.g.ChatFrame3 if tab else berk.g.GuildCirclePopOut.smf).lines.values())
        assert any(b"eski mesaj" in l for l in lines())
        berk.g.NS.LeaveLink()
        assert lines() == [], lines()
        assert berk.lua("NS.HistoryCount()") == 0
        berk.L.eval(b"NS.SetLinkString")(key)
        net.run(5)
        ali.slash("GUILDCIRCLECHAT", "yeni mesaj")
        net.run(1.5)
        assert len(lines()) == 1 and b"yeni mesaj" in lines()[0], lines()


def test_roles(net):
    ali, berk, _ = setup_pair(net)
    ali.g.CFG.rank = 0
    ali.g.CFG.officer = True
    ali.slash("GUILDCIRCLECHAT", "lider yazdi")
    berk.g.CFG.officer = True
    berk.slash("GUILDCIRCLECHAT", "officer yazdi")
    net.run(1.5)
    for c in (ali, berk):
        l = next(l for l in c.popout_lines() if "lider yazdi" in l)
        assert "[Ali Kaya]|h|r |cffffd100[Lider]|r: " in l, l
        l = next(l for l in c.popout_lines() if "officer yazdi" in l)
        assert "[Officer]" in l and "[Lider]" not in l, l
    berk.g.CFG.officer = False
    berk.slash("GUILDCIRCLECHAT", "uye yazdi")
    net.run(1.5)
    l = next(l for l in ali.popout_lines() if "uye yazdi" in l)
    assert "[Officer]" not in l and "[Lider]" not in l
    # kendi guildimizde lider belliyse başkası lider görünemez
    ali.L.execute(b"CFG.roster[1][3] = 0")
    ali.g.Fire(b"GUILD_ROSTER_UPDATE")
    net.run(5)
    ali.L.eval(b"NS.OnPayload")(b"GCircle", b"v1|M|z1+L|AL|1|sahte lider", b"Ayse Demir")
    l = next(l for l in ali.popout_lines() if "sahte lider" in l)
    assert "[Lider]" not in l, l


def test_settings_migration(net):
    c = Client(net, "Ali", "Kaya", "Alfa", ALFA)
    c.L.execute(b"GuildCircleDB = { fullNames = false, sound = true, mode = 'tab' }")
    c.g.Fire(b"ADDON_LOADED", b"GuildCircle")
    db = c.g.GuildCircleDB
    assert db.fullNames is True and db.sound is None and db.mode == b"tab"
    db.fullNames = False
    c.g.Fire(b"ADDON_LOADED", b"GuildCircle")
    assert db.fullNames is False, "kullanıcının seçimi korunmalı"


def test_whisper_click_and_font(net):
    ali, berk, _ = setup_pair(net)
    ali.slash("GUILDCIRCLECHAT", "tikla")
    net.run(1)
    smf = berk.g.GuildCirclePopOut.smf
    smf.scripts.OnHyperlinkClick(smf, b"player:Ali Kaya", b"[Ali]", b"LeftButton")
    ref = berk.g.LAST_ITEMREF
    assert ref.link == b"player:Ali Kaya"
    assert berk.L.eval(b"LAST_ITEMREF.frame == ChatFrame1"), "tiklama gecerli bir sohbet penceresine gitmeli"
    assert smf.fontPath == berk.g.ChatFrame1.fontPath, "pencere sohbet fontunu kullanmali"
    assert berk.g.GuildCirclePopOut.edit.fontPath == berk.g.ChatFrame1.fontPath


def type_into(eb, text):
    eb.SetText(eb, b(text))
    h = eb.scripts.OnTextChanged
    if h:
        h(eb, True)


def click(btn):
    btn.scripts.OnClick(btn, b"LeftButton")


def test_onboarding_ui_flow(net):
    ali = Client(net, "Ali", "Kaya", "Alfa", ALFA)
    berk = Client(net, "Berk", "Can", "Beta", BETA)
    net.run(6)
    main = ali.g.GuildCircleMain
    assert main is not None and main.shown, "ilk açılışta tanıtım görünmeli"
    assert ali.lua("NS.Main.Current()") == b"welcome"
    assert ali.g.NS.db.onboarded
    assert main.title.fontPath == ali.g.ChatFrame1.fontPath, "başlık sohbet fontu olmalı"
    # ikinci girişte tekrar gösterilmez
    ali.g.NS.Main.Hide()
    ali.g.NS.ActivateLink()
    assert not main.shown

    # Ali: Bağlantı kur
    ali.g.NS.Main.Show()
    assert not _view(ali, "welcome").back.shown, "bağlı değilken Geri yok"
    click(_view(ali, "welcome").create)
    assert ali.lua("NS.Main.Current()") == b"create"
    cv = _view(ali, "create")
    assert cv.ownName.text == b"Alfa" and cv.ownTag.text == b"ALF"
    row = cv.rows[1]
    type_into(row.name, "Beta Takimi")
    assert row.tag.text == b"BT", row.tag.text
    # boş isimle hata yok; iki guild aynı etiket -> hata gösterilir
    type_into(cv.ownTag, "BT")
    click(cv.go)
    assert cv.err.shown and ali.lua("NS.Main.Current()") == b"create"
    type_into(cv.ownTag, "AL")
    type_into(row.name, "Beta")
    row.tag.SetText(row.tag, b"BE")
    row.tag.scripts.OnTextChanged(row.tag, True)
    click(cv.add)
    assert cv.shownRows == 2
    click(cv.go)
    assert ali.lua("NS.Main.Current()") == b"linked", cv.err.text
    key = ali.g.NS.db.linkString
    assert key and key[:8] == b"GCLINK1:"
    lv = _view(ali, "linked")
    assert lv.key.text == key
    click(lv.copy)
    assert lv.key.focus and lv.key.highlighted and lv.copyHint.shown
    # salt okunur: yazmaya çalışınca anahtar geri gelir
    type_into(lv.key, "bozuk")
    assert lv.key.text == key

    # Berk: Anahtarım var
    berk.g.NS.Main.Show()
    click(_view(berk, "welcome").join)
    jv = _view(berk, "join")
    assert jv.key.focus
    type_into(jv.key, "GCLINK1:bozuk")
    click(jv.go)
    assert jv.err.shown and berk.lua("NS.Main.Current()") == b"join"
    type_into(jv.key, key.decode())
    click(jv.go)
    assert berk.lua("NS.Main.Current()") == b"linked"
    net.run(40)
    ali.slash("GUILDCIRCLECHAT", "selam")
    net.run(1)
    assert any("selam" in l for l in berk.popout_lines())

    # Çık: onay ekranı, Vazgeç geri döner, Evet çıkarır
    click(_view(berk, "linked").leave)
    assert berk.lua("NS.Main.Current()") == b"leave"
    click(_view(berk, "leave").no)
    assert berk.lua("NS.Main.Current()") == b"linked"
    click(_view(berk, "linked").leave)
    click(_view(berk, "leave").yes)
    assert berk.g.NS.db.linkString is None
    assert berk.lua("NS.Main.Current()") == b"welcome"


def _view(client, name):
    return client.lua(f"NS.Main._views.{name}")


def test_minimap_and_slash(net):
    ali, berk, key = setup_pair(net)
    btn = ali.g.GuildCircleMinimapButton
    assert btn is not None and btn.shown
    ali.g.NS.Main.Hide()
    btn.scripts.OnClick(btn, b"RightButton")
    assert ali.lua("NS.Main.Current()") == b"linked"
    btn.scripts.OnClick(btn, b"RightButton")
    assert not ali.g.GuildCircleMain.shown
    pop = ali.g.GuildCirclePopOut
    was = pop.shown
    btn.scripts.OnClick(btn, b"LeftButton")
    assert pop.shown != was, "sol tık sohbet penceresini açıp kapatmalı"
    ali.g.NS.MinimapButton.SetShown(False)
    assert not btn.shown and ali.g.NS.db.minimap.hide
    ali.slash("GUILDCIRCLE", "")
    assert ali.lua("NS.Main.Current()") == b"linked"
    ali.slash("GUILDCIRCLE", "leave")
    assert ali.lua("NS.Main.Current()") == b"leave"
    assert ali.g.NS.db.linkString == key, "leave komutu onaysız çıkmamalı"
    click(_view(ali, "leave").no)
    click(_view(ali, "linked").help)
    wv = _view(ali, "welcome")
    assert ali.lua("NS.Main.Current()") == b"welcome" and wv.back.shown
    click(wv.back)
    assert ali.lua("NS.Main.Current()") == b"linked"
    ali.slash("GUILDCIRCLE", "tanıtım")
    assert ali.lua("NS.Main.Current()") == b"welcome"
    # setup_pair ile kurulan kullanıcıya tanıtım gösterilmez mi? (anahtar 6 sn içinde yoktu, gösterilir)
    assert berk.g.NS.db.onboarded


def test_mini_box(net):
    ali, berk, _ = setup_pair(net)
    box = ali.g.GuildCircleMini
    assert box is not None and box.shown
    t = box.text.text.decode()
    assert "Ortak sohbet" in t and "AL · BE" in t, t
    assert box.text.fontPath == ali.g.ChatFrame1.fontPath
    ali.g.NS.Main.Hide()
    box.scripts.OnClick(box, b"LeftButton")
    assert ali.lua("NS.Main.Current()") == b"linked"
    box.scripts.OnClick(box, b"LeftButton")
    assert not ali.g.GuildCircleMain.shown
    ali.g.NS.Mini.SetShown(False)
    assert not box.shown and not ali.g.NS.db.mini.shown
    # bağlantı yokken
    ali.g.NS.Mini.SetShown(True)
    ali.g.NS.LeaveLink()
    assert "bağlı değil" in box.text.text.decode()


def test_switch_popout_tab(net):
    ali, berk, _ = setup_pair(net)
    pop = berk.g.GuildCirclePopOut
    assert pop.shown and berk.g.NS.db.mode == b"popout"
    ali.slash("GUILDCIRCLECHAT", "ilk")
    net.run(1.5)
    click(pop.toTab)
    assert berk.g.NS.db.mode == b"tab" and not pop.shown
    lines = [l.decode() for l in berk.g.ChatFrame3.lines.values()]
    assert any("ilk" in l for l in lines), lines
    sw = berk.lua("NS.Tab._SwitchButton()")
    assert sw is not None and sw.shown and sw.text == "Pencereye taşı".encode()
    # sekmedeyken gelen mesaj, pencereye geçince pencerede görünür
    ali.slash("GUILDCIRCLECHAT", "ikinci")
    net.run(1.5)
    click(sw)
    assert berk.g.NS.db.mode == b"popout" and pop.shown and not sw.shown
    assert berk.lua("CHATNAMES[3]") == b"", "kendi sekmemiz kapanmalı"
    assert any("ikinci" in l for l in berk.popout_lines())
    # pencere modunda gelen mesaj, sekmeye dönünce "Birleşik" sekmesinde de olur (tek kopya)
    ali.slash("GUILDCIRCLECHAT", "ucuncu")
    net.run(1.5)
    click(pop.toTab)
    lines = [l.decode() for l in berk.g.ChatFrame3.lines.values()]
    assert sum("ucuncu" in l for l in lines) == 1 and sum("ilk" in l for l in lines) == 1, lines
    assert berk.g.OPENED_WINDOWS == 2 and berk.lua("CHATNAMES[3]") == b"GuildCircle"


def test_switch_to_closed_tab(net):
    ali, berk, _ = setup_pair(net)
    pop = berk.g.GuildCirclePopOut
    click(pop.toTab)
    assert berk.g.OPENED_WINDOWS == 1
    click(berk.lua("NS.Tab._SwitchButton()"))
    # kullanıcı "Birleşik" sekmesini kapattı
    berk.lua("(function() CHATNAMES[3] = '' end)()")
    ali.slash("GUILDCIRCLECHAT", "kapaliyken")
    net.run(1.5)
    click(pop.toTab)
    assert berk.g.NS.db.mode == b"tab" and berk.g.OPENED_WINDOWS == 2, "sekme yeniden açılmalı"
    assert berk.g.NS.db.tabID == 3
    lines = [l.decode() for l in berk.g.ChatFrame3.lines.values()]
    assert sum("kapaliyken" in l for l in lines) == 1, lines
    # sekme açılamazsa pencerede kalınır
    click(berk.lua("NS.Tab._SwitchButton()"))
    berk.lua("(function() CHATNAMES[3] = ''; FCF_OpenNewWindow = function() return nil end end)()")
    click(pop.toTab)
    assert berk.g.NS.db.mode == b"popout" and pop.shown
    assert any("açılamadı" in p for p in berk.prints())


def test_tab_closed_falls_back(net):
    ali, berk, _ = setup_pair(net)
    pop = berk.g.GuildCirclePopOut
    click(pop.toTab)
    assert berk.g.NS.db.mode == b"tab" and not pop.shown
    # sekme sağ tık > kapat
    berk.g.FCF_Close(berk.g.ChatFrame3)
    assert berk.g.NS.db.mode == b"popout" and pop.shown
    assert any("ayrı pencereye" in p for p in berk.prints())
    # başka bir yoldan yok olduysa: ilk mesajda pencereye geçilir, mesaj kaybolmaz
    click(pop.toTab)
    berk.lua("(function() CHATNAMES[3] = '' end)()")
    ali.slash("GUILDCIRCLECHAT", "kayip olmasin")
    net.run(1.5)
    assert berk.g.NS.db.mode == b"popout" and pop.shown
    assert sum("kayip olmasin" in l for l in berk.popout_lines()) == 1
    assert not any("kayip olmasin" in l.decode() for l in berk.g.ChatFrame1.lines.values()), "ana sohbete düşmemeli"


def test_tab_names_and_user_tab(net):
    ali, berk, _ = setup_pair(net)
    # eski sürümün "Birleşik" sekmesi yeniden kullanılır ve ASCII ada çevrilir
    renamed = []
    berk.g.FCF_SetWindowName = lambda f, n, *a: renamed.append(n)
    berk.lua("(function() CHATNAMES[3] = 'Birleşik' end)()")
    berk.g.NS.db.tabID = 9
    click(berk.g.GuildCirclePopOut.toTab)
    assert berk.g.NS.db.tabID == 3 and berk.g.OPENED_WINDOWS is None, "eski sekme yeniden kullanılmalı"
    assert renamed == [b"GuildCircle"], renamed
    # kullanıcının kendi seçtiği sekme pencereye geçince kapanmaz
    berk.lua("(function() CHATNAMES[3] = '' end)()")
    berk.g.NS.Tab.Select(1)
    berk.g.NS.Display.SwitchTo(b"popout")
    berk.g.NS.Display.SwitchTo(b"tab")
    click(berk.lua("NS.Tab._SwitchButton()"))
    assert berk.lua("CHATNAMES[1]") == b"General"
    assert berk.g.NS.db.mode == b"popout"


def test_guild_colors(net):
    ali = Client(net, "Ali", "Kaya", "Alfa", ALFA)
    berk = Client(net, "Berk", "Can", "Beta", BETA)
    net.run(6)
    click(_view(ali, "welcome").create)
    cv = _view(ali, "create")
    row = cv.rows[1]
    type_into(row.name, "Beta")
    row.tag.SetText(row.tag, b"BE")
    row.tag.scripts.OnTextChanged(row.tag, True)
    # varsayılan renkler farklı
    assert abs(cv.own.color.r - row.color.r) + abs(cv.own.color.g - row.color.g) + abs(cv.own.color.b - row.color.b) > 0.3
    # Beta için kırmızı seç
    click(row.swatch)
    ali.lua("(function() PICK_R, PICK_G, PICK_B = 1, 0.2, 0.2 end)()")
    ali.g.ColorPickerFrame.info.swatchFunc()
    assert abs(row.color.r - 1) < 1e-9 and abs(row.color.g - 0.2) < 1e-9
    # vazgeç: önceki renge döner
    click(row.swatch)
    ali.lua("(function() PICK_R, PICK_G, PICK_B = 0, 0, 1 end)()")
    ali.g.ColorPickerFrame.info.swatchFunc()
    ali.g.ColorPickerFrame.info.cancelFunc(ali.lua("{ r = 1, g = 0.2, b = 0.2 }"))
    assert abs(row.color.b - 0.2) < 1e-9
    click(cv.go)
    assert ali.lua("NS.Main.Current()") == b"linked", cv.err.text
    key = ali.g.NS.db.linkString
    # anahtar renkleri taşır
    link = ali.lua("NS.Link.Decode")(key)
    be = link.byTag[b"BE"]
    assert abs(be.color.r - 1) < 0.01 and abs(be.color.g - 0.2) < 0.01, (be.color.r, be.color.g)
    assert "|cff" in _view(ali, "linked").guilds.text.decode()
    ok = berk.L.eval(b"NS.SetLinkString")(key)
    assert ok
    net.run(40)
    # Berk (Beta) yazar: Ali'nin penceresinde satır Beta renginde
    berk.slash("GUILDCIRCLECHAT", "renkli")
    net.run(1.5)
    smf = ali.g.GuildCirclePopOut.smf
    assert any("renkli" in l for l in ali.popout_lines())
    c = smf.lastColor
    assert abs(c[1] - 1) < 0.01 and abs(c[2] - 0.2) < 0.01, list(c.values())
    # Ali (Alfa) yazar: varsayılan ilk renk
    ali.slash("GUILDCIRCLECHAT", "mavi")
    net.run(1.5)
    c = berk.g.GuildCirclePopOut.smf.lastColor
    assert abs(c[1] - 0.25) < 0.01 and abs(c[2] - 1) < 0.01 and abs(c[3] - 0.25) < 0.01, list(c.values())
    # oyuncu guild sohbeti rengini değiştirmişse o kullanılır
    ali.lua("(function() ChatTypeInfo = { GUILD = { r = 0.1, g = 0.7, b = 0.3 } } end)()")
    assert abs(ali.lua("NS.Link.DefaultColor(1)").g - 0.7) < 1e-9


def test_old_key_without_colors(net):
    ali, berk, _ = setup_pair(net)
    berk.g.NS.db.color.r, berk.g.NS.db.color.g, berk.g.NS.db.color.b = 0.1, 0.2, 0.3
    ali.slash("GUILDCIRCLECHAT", "eski")
    net.run(1.5)
    c = berk.g.GuildCirclePopOut.smf.lastColor
    assert abs(c[1] - 0.1) < 1e-9 and abs(c[3] - 0.3) < 1e-9
    # bozuk renk alanı reddedilir
    bad = ali.lua("NS.Link.Encode('gbabcdefgh', 'pw', { {name='A', tag='A'} })")
    assert ali.lua("NS.Link.Decode")(bad)


def test_typing_in_tab(net):
    ali, berk, _ = setup_pair(net)
    # "Sekmeye taşı" yalnız dock seçimini değiştirir; SELECTED_CHAT_FRAME eski sekmede kalır (gerçek oyundaki gibi)
    berk.lua("(function() SELECTED_CHAT_FRAME = ChatFrame1 end)()")
    click(berk.g.GuildCirclePopOut.toTab)
    eb = berk.lua('MakeEditBox("ChatFrame1EditBox")')
    header = berk.g.ChatFrame1EditBoxHeader
    reg = berk.g.EventRegistry

    def focus():
        reg.TriggerEvent(reg, b"ChatFrame.OnEditBoxFocusGained", eb)

    def send(text):
        eb.SetText(eb, b(text))
        reg.TriggerEvent(reg, b"ChatFrame.OnEditBoxPreSendText", eb)
        return eb.text

    # düz metin ortak sohbete gider, Blizzard'a boş kalır
    focus()
    assert header.text == "GuildCircle:".encode(), header.text
    assert send("sekmeden selam") == b""
    assert list(eb.history.values()) == [b"sekmeden selam"]
    net.run(1.5)
    assert any("sekmeden selam" in l for l in ali.popout_lines())

    # "/" ile başlayan komutlar Blizzard'a kalır ve başlık geri gelir
    focus()
    eb.SetText(eb, b"/")
    eb.scripts.OnChar(eb, b"/")
    assert header.text == b"Say:"
    eb.chatType = b"GUILD"
    assert send("guilde gitsin") == b"guilde gitsin"

    # isme tıklayıp açılan fısıltı yakalanmaz
    eb.chatType, eb.sticky = b"WHISPER", b"SAY"
    focus()
    assert send("fisilti") == b"fisilti"
    eb.chatType = b"SAY"

    # hız sınırı: metin kaybolmaz, kutu aynı metinle yeniden açılır
    focus()
    send("bir")
    send("iki")
    net.run(0.1)
    assert berk.g.OPENED_CHAT == b"iki"

    # başka sekme seçiliyse (General) dokunulmaz
    berk.lua("(function() ClickTab(ChatFrame1) end)()")
    net.run(1.5)
    focus()
    assert send("genel") == b"genel"
    # pencere modundayken de dokunulmaz
    berk.lua("(function() ClickTab(ChatFrame3) end)()")
    click(berk.lua("NS.Tab._SwitchButton()"))
    focus()
    assert send("pencere modu") == b"pencere modu"


def test_language(net):
    en = Client(net, "Eve", "Stone", "Alfa", ALFA, locale="enUS")
    net.run(6)
    assert en.g.NS.language == b"en"
    assert en.g.NS.L.BTN_CREATE == b"Create a new circle"
    # tanıtım ekranında dil bağlantısı yok
    assert en.lua("rawget(NS.Main._views.welcome, \"lang\")") is None
    # ayarlar: Türkçe seçilir, yeniden yükleme düğmesi çıkar
    panel_open = en.lua("(function() for _, f in ipairs(FRAMES) do if f.scripts.OnShow and f.name == 'GuildCircle' then f.shown = false; f:Show(); return true end end end)()")
    assert panel_open
    w = en.lua("NS.Options._w")
    assert w.langEN.checked and not w.langTR.checked and not w.langReload.shown
    w.langTR.checked = True
    w.langTR.scripts.OnClick(w.langTR)
    assert en.g.NS.db.language == b"tr" and w.langReload.shown and w.langNote.shown
    assert en.g.NS.language == b"en", "metinler yeniden yüklenene kadar değişmez"
    click(w.langReload)
    assert en.g.RELOADED
    en.g.NS.ApplyLanguage(en.g.NS.db.language)
    assert en.g.NS.L.BTN_CREATE == "Yeni ortak sohbet oluştur".encode()
    # Türkçe istemci kendiliğinden Türkçe
    tr = Client(net, "Ali", "Kaya", "Alfa", ALFA)
    net.run(6)
    assert tr.g.NS.language == b"tr"
    # her iki dilde de aynı anahtarlar
    keys = lambda c: set(c.lua("(function() local t = {} for k in pairs(NS.L) do t[#t+1] = k end return t end)()").values())
    k_tr = keys(tr)
    tr.g.NS.ApplyLanguage(b"en")
    assert k_tr == keys(tr)


def main():
    pat = sys.argv[1] if len(sys.argv) > 1 else ""
    tests = [(n, f) for n, f in globals().items() if n.startswith("test_") and pat in n]
    failed = 0
    for name, fn in tests:
        try:
            fn(Net())
            print(f"OK    {name}")
        except Exception:
            failed += 1
            print(f"HATA  {name}")
            traceback.print_exc()
    print(f"\n{len(tests) - failed}/{len(tests)} gecti")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
