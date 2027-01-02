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
        self.drain = None       # saniyede kaç mesaj dağıtılır (gönderen başına, sunucudaki sıra); None = sınırsız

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
    def __init__(self, net, name, surname, guild, roster, realm="Realm1", class_id=1, ts=None, locale="trTR", key=None, saved=None):
        self.net = net
        self.name, self.surname = name, surname
        self.full = f"{name} {surname}"
        self.buckets = {}
        self.drained = 0.0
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
        if key:     # daha önce katılmış oyuncu yeniden giriyor
            g.GuildCircleDB = L.table_from({b"linkString": key, b"onboarded": True, b"schema": 2})
        if saved:   # önceki oturumun kaydı (dump_db)
            g.GuildCircleDB = L.eval(saved)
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
        delay = 0.05
        if self.net.drain:      # sunucu kabul eder ama sırayla, yavaş dağıtır
            self.drained = max(self.drained, self.net.now) + 1 / self.net.drain
            delay += self.drained - self.net.now
        for m in list(self.net.channels[name]["members"]):
            def deliver(m=m):
                no = m.chan_no.get(name, 0)
                if no:
                    m.g.Fire(b"CHAT_MSG_ADDON", prefix, msg, b"CHANNEL", sender, b"", 0, no, name, 0)
            self.net.at(delay, deliver)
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
    assert ali.g.OPENED_CHAT == b"/gc iki"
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
    berk.g.NS.Display.SwitchTo(b"tab")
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


def _rows(client):
    out = []
    for r in client.g.GuildCircleRoster.rows.values():
        if r.shown:
            out.append(tuple((lambda t: t.decode() if isinstance(t, bytes) else t)(c.text) for c in r.cells.values()))
    return out


def _sync_sent(net, letter, since=0):
    return [(s, m) for s, p, m in net.sent[since:] if p == b"GCircleS" and m.startswith(b"v1|" + letter + b"|")]


def _set_member(client, i, online=True, rank=5, zone="Zone", level=60):
    r = client.g.CFG.roster[i]
    r[2], r[3], r[4], r[5] = online, rank, b(zone), level


def test_members_window(net):
    ali, berk, _ = setup_pair(net)
    _set_member(berk, 1, zone="Ironforge", level=42, rank=0)
    _set_member(berk, 2, online=False)
    _set_member(ali, 2, online=False)
    mark = len(net.sent)
    net.run(120)
    assert not [m for _, p, m in net.sent[mark:] if m[3:5] in (b"W|", b"A|", b"O|")], "pencere kapalıyken mesaj gitmemeli"
    ali.g.NS.Main.Show(b"linked")
    click(_view(ali, "linked").roster)
    assert "bekleniyor" in ali.g.GuildCircleRoster.status.text.decode()
    net.run(6)
    rows = _rows(ali)
    assert [(r[0], r[2], r[3], r[4]) for r in rows if "Berk Can" in r[1]] == [("BE", 42, "Rank0", "Ironforge")], rows
    assert not any("Banu" in r[1] or "Ayse" in r[1] for r in rows), "çevrimdışı görünmemeli"
    assert {r[0] for r in rows} == {"AL", "BE"}
    tabs = [t.text.decode() for t in ali.g.GuildCircleRoster.tabs.values()]
    assert tabs == ["Hepsi", "AL 2/3", "BE 1/2"], tabs
    assert not any(b"gizli" in m for _, _, m in net.sent), "notlar paylaşılmamalı"
    # yaklaşık dakikada bir yenilenir
    _set_member(berk, 2)
    mark = len(net.sent)
    net.run(75)
    assert any("Banu Er" in r[1] for r in _rows(ali))
    assert len(_sync_sent(net, b"O", mark)) <= 2
    # guild sekmesi, sıralama, arama, fısıltı
    f = ali.g.GuildCircleRoster
    click(f.tabs[3])
    assert {r[0] for r in _rows(ali)} == {"BE"}
    click(f.headers[3])
    assert [r[2] for r in _rows(ali)] == [60, 42]
    f.search.text = b"BERK"
    f.search.scripts.OnTextChanged(f.search)
    assert len(_rows(ali)) == 1
    f.rows[1].scripts.OnClick(f.rows[1], b"LeftButton")
    assert ali.g.LAST_ITEMREF.link == b"player:Berk Can"
    # kapanınca durur, sohbetten çıkınca kapanır
    ali.g.NS.RosterWindow.Hide()
    mark = len(net.sent)
    net.run(150)
    assert not _sync_sent(net, b"W", mark)
    ali.g.NS.RosterWindow.Show()
    ali.g.NS.LeaveLink()
    assert not f.shown
    assert ali.g.CountOnUpdate() == 0


def test_members_offline(net):
    names = [f"Uye{i:04d} Soyadi" for i in range(499)]
    ali, berk = Client(net, "Ali", "Kaya", "Alfa", roster_of("Ali Kaya", *names)), Client(net, "Berk", "Can", "Beta", BETA)
    for i in range(1, 501):
        _set_member(ali, i, online=i <= 40, rank=i % 3, level=5 if i == 500 else 60)
    _set_member(berk, 2, online=False)
    net.run(6)
    key = ali.L.eval(b'NS.Link.CreateFromText("Alfa=AL\\nBeta=BE")')
    ali.L.eval(b"NS.SetLinkString")(key)
    berk.L.eval(b"NS.SetLinkString")(key)
    net.run(60)
    berk.g.NS.RosterWindow.Show()
    net.run(15)
    f = berk.g.GuildCircleRoster
    asked = [i for i, (_, _, m) in enumerate(net.sent) if b"|V|" in m[:6]]
    first = [i for i, (_, _, m) in enumerate(net.sent) if b"O|AL|" in m]
    assert asked and first and first[0] < asked[0], "kutu işaretlenmeden de sorulmalı, ama çevrimiçilerden sonra"
    assert not any("Banu" in r[1] for r in _rows(berk))
    def tick_box(on):
        f.offline.checked = on
        click(f.offline)
    mark, t0 = len(net.sent), net.now
    tick_box(True)
    click(f.tabs[3])
    assert [r[4] for r in _rows(berk) if "Banu Er" in r[1]] == ["Çevrimdışı"], "kendi guildimiz hemen görünmeli"
    click(f.tabs[1])
    net.run(8)
    assert "geliyor: AL" in f.status.text.decode()
    offline = lambda: berk.L.eval(b'(function() local l, d = NS.Members.Offline("AL") return #l, d end)()')
    n, done = offline()
    assert 0 < n < 460 and not done, "geldikçe görünmeli"
    while not offline()[1] and net.now - t0 < 120:
        net.run(1)
    print(f"      500 uyenin tamami: {len(net.sent) - mark} mesaj, {net.now - t0:.0f} sn")
    assert offline()[0] == 460
    click(f.tabs[2])
    rows = _rows(berk)
    assert rows[0][4] == "Zone", "çevrimiçiler üstte"
    f.search.text = b"uye0498"
    f.search.scripts.OnTextChanged(f.search)
    row, = _rows(berk)
    assert "Uye0498 Soyadi" in row[1] and row[2:] == (5, "Rank2", "Çevrimdışı"), row
    f.search.text = b""
    # kutu kalkınca yalnız çevrimiçiler, yeni istek yok
    tick_box(False)
    mark = len(net.sent)
    net.run(60)
    assert all(r[4] != "Çevrimdışı" for r in _rows(berk)) and not _sync_sent(net, b"V", mark)
    # yeniden işaretlenince eldeki liste hemen görünür, sormaz
    tick_box(True)
    assert offline()[0] == 460
    net.run(30)
    assert not _sync_sent(net, b"V", mark)


def test_linked_right_after_login(net):
    """Kanala 5 sn sonra bağlanılır; o arada kayıtlı sohbet 'bağlı değil' sayılmamalı."""
    ali, berk, key = setup_pair(net)
    ayse = Client(net, "Ayse", "Demir", "Alfa", ALFA, key=key)
    net.run(1)
    ayse.g.NS.RosterWindow.Show()
    f = ayse.g.GuildCircleRoster
    assert f is not None and f.shown and ayse.g.GuildCircleMain is None, "üyeler yerine tanıtım açılmamalı"
    ayse.slash("GUILDCIRCLE", "")
    assert ayse.lua("NS.Main.Current()") == b"linked"
    assert "Bağlanıyor" in _view(ayse, "linked").status.text.decode()
    assert "Bağlanıyor" in ayse.g.GuildCircleMini.text.text.decode()
    ayse.slash("GUILDCIRCLECHAT", "erken")
    net.run(0.5)
    assert ayse.g.OPENED_CHAT == b"/gc erken" and not any("bağlı değilsin" in p for p in ayse.prints())
    net.run(3)
    assert any("Ali Kaya" in r[1] for r in _rows(ayse)), "kendi guildimiz bağlanmayı beklemez"
    net.run(20)
    assert f.shown, "bağlanınca pencere kapanmamalı"
    assert {r[0] for r in _rows(ayse)} == {"AL", "BE"}, _rows(ayse)
    ayse.slash("GUILDCIRCLECHAT", "artik oldu")
    net.run(1.5)
    assert any("artik oldu" in l for l in berk.popout_lines())
    ayse.g.NS.LeaveLink()
    assert not f.shown


def test_guild_window_icon(net):
    ali, berk, _ = setup_pair(net)
    assert ali.g.GuildCircleGuildTab is None
    ali.L.execute(b"""CommunitiesFrame = CreateFrame("Frame")
        for _, k in ipairs({ "ChatTab", "RosterTab", "GuildBenefitsTab", "GuildInfoTab", "GuildPreferredPlaySettingsTab" }) do
            CommunitiesFrame[k] = CreateFrame("CheckButton")
        end
        CommunitiesFrame.GuildPreferredPlaySettingsTab:Hide()""")
    ali.g.Fire(b"ADDON_LOADED", b"Blizzard_Communities")
    tab = ali.g.GuildCircleGuildTab
    same = lambda k: ali.lua(f"GuildCircleGuildTab.anchor == CommunitiesFrame.{k}")
    assert tab.shown and same("GuildInfoTab") and not tab.check.shown
    ali.lua("CommunitiesFrame.GuildPreferredPlaySettingsTab:Show()")
    net.run(0.5)
    assert same("GuildPreferredPlaySettingsTab"), "beşinci sekme çıkınca altına inmeli"
    click(tab)
    assert ali.g.GuildCircleRoster.shown and tab.check.shown
    click(tab)
    assert not ali.g.GuildCircleRoster.shown and not tab.check.shown
    ali.L.execute(b"""for _, k in ipairs({ "ChatTab", "RosterTab", "GuildBenefitsTab", "GuildInfoTab", "GuildPreferredPlaySettingsTab" }) do
        CommunitiesFrame[k]:Hide() end""")
    net.run(0.5)
    assert not tab.shown, "sekmeler gizliyken biz de gizli"
    # ortak sohbet yokken tık ana pencereyi açar
    ali.g.NS.LeaveLink()
    ali.g.NS.Main.Hide()
    click(tab)
    assert ali.g.GuildCircleMain.shown


def test_members_single_answer(net):
    """Aynı guildden birçok addon kullanıcısı varken tek kişi cevaplar; cevabı herkes saklar."""
    ali, berk, key = setup_pair(net)
    banu = Client(net, "Banu", "Er", "Beta", BETA)
    ayse = Client(net, "Ayse", "Demir", "Alfa", ALFA)
    net.run(6)
    for c in (banu, ayse):
        c.L.eval(b"NS.SetLinkString")(key)
    net.run(60)
    ali.g.NS.RosterWindow.Show()
    net.run(10)
    assert len(_sync_sent(net, b"A")) == 1 and len(_sync_sent(net, b"O")) == 1
    ayse.g.NS.RosterWindow.Show()
    assert any("Berk Can" in r[1] for r in _rows(ayse)), "daha önce duyulan cevap hemen görünmeli"
    net.run(10)
    assert len(_sync_sent(net, b"O")) == 1
    # yayıncı (Banu) eski sürümdeyse diğeri cevaplar
    banu.L.execute(b"NS.handlers.W, NS.handlers.A, NS.handlers.O = nil, nil, nil")
    mark = len(net.sent)
    net.run(90)
    answers = _sync_sent(net, b"O", mark)
    assert answers and all(s is berk for s, _ in answers), answers
    # eski sürüm sohbete devam eder
    ali.slash("GUILDCIRCLECHAT", "eski surume selam")
    net.run(1.5)
    assert any("eski surume selam" in l for l in banu.popout_lines())


def test_members_no_answer(net):
    ali, berk, _ = setup_pair(net)
    ali.g.NS.RosterWindow.Show()
    net.run(6)
    assert any("Berk Can" in r[1] for r in _rows(ali))
    for ch in net.channels.values():
        ch["members"].discard(berk)
    net.run(240)
    assert not any("Berk Can" in r[1] for r in _rows(ali)), "eski bilgi çevrimiçi diye kalmamalı"
    st = ali.g.GuildCircleRoster.status.text.decode()
    assert "Son bilinen liste: BE" in st, st
    assert any("Ali Kaya" in r[1] for r in _rows(ali)), "kendi guildimiz görünmeye devam eder"


def test_members_rejects_outsider(net):
    ali, berk, _ = setup_pair(net)
    ali.g.NS.RosterWindow.Show()
    net.run(6)
    berk.g.NS.SendBody(b"GCircleS", b"O|AL|1|x|y|Ali Kaya:1:1:1:1")
    ali.g.NS.OnPayload(b"GCircleS", b"v1|O|BE|9|x|y|Hirsiz Kisi:1:1:1:1", b"Hirsiz Kisi")
    ali.g.NS.OnPayload(b"GCircleS", b"v1|O|BE|9|x||Hirsiz Kisi:1:1:9:9,Berk Can:7:1:9:9,bozuk", b"Berk Can")
    net.run(1)
    rows = _rows(ali)
    assert not any("Hirsiz" in r[1] for r in rows)
    assert [r[2] for r in rows if "Berk Can" in r[1]] == [7] and [r[2] for r in rows if "Ali Kaya" in r[1]] == [60]


def test_chat_during_member_sync(net):
    """Kalabalık guildin listesi giderken, sunucu yavaş dağıtsa bile sohbet gecikmemeli."""
    names = [f"Uye{i:04d} Soyadi" for i in range(915)]
    ali, berk = Client(net, "Ali", "Kaya", "Alfa", roster_of("Ali Kaya", *names)), Client(net, "Berk", "Can", "Beta", BETA)
    for i in range(1, 916):
        _set_member(ali, i, online=i <= 42, rank=i % 6, zone=f"Bolge {i % 20}")
    net.run(6)
    net.drain = 0.5
    key = ali.L.eval(b'NS.Link.CreateFromText("Alfa=AL\\nBeta=BE")')
    ali.L.eval(b"NS.SetLinkString")(key)
    berk.L.eval(b"NS.SetLinkString")(key)
    net.run(3)
    berk.g.NS.RosterWindow.Show()
    berk.g.NS.Members.WantOffline(True)
    start, worst = net.now, 0
    for i in range(40):
        ali.slash("GUILDCIRCLECHAT", f"deneme{i}.")
        t0 = net.now
        while not any(f"deneme{i}." in l for l in berk.popout_lines()):
            net.run(0.25)
            assert net.now - t0 < 120, f"deneme{i} hiç gelmedi"
        worst = max(worst, net.now - t0)
        net.run(5)
    t0 = net.now
    while not berk.g.NS.Members.Offline(b"AL")[1] and net.now - t0 < 900:
        net.run(5)
    offline, done = berk.g.NS.Members.Offline(b"AL")
    full = sum(1 for _, _, m in net.sent if b"F|AL|1|" in m)
    lists = len({m.split(b"|")[2] for c, _, m in net.sent if c is ali and m[:5] == b"v1|C|" and b"|R|AL|" in m or b"R|AL|" in m[:30]})
    assert lists == 1, f"isim listesi {lists} kez gönderildi"
    print(f"      en uzun sohbet gecikmesi {worst:.1f} sn, liste {net.now - start:.0f} sn")
    assert done and len(list(offline.values())) == 916 - 42 - 1, len(list(offline.values()))
    assert full == 1, f"bütün liste {full} kez gönderildi"
    assert worst <= 5, worst


def test_members_addon_mark(net):
    """Addonu kullananlar işaretlenir: önce girmiş sessizler ve çevrimdışılar da zamanla öğrenilir."""
    alfa = roster_of("Ali Kaya", "Ayse Demir", "Ahmet Yilmaz", "Veli Tas")
    ali, berk = Client(net, "Ali", "Kaya", "Alfa", alfa), Client(net, "Berk", "Can", "Beta", BETA)
    net.run(6)
    key = ali.L.eval(b'NS.Link.CreateFromText("Alfa=AL\\nBeta=BE")')
    for c in (ali, berk):
        c.L.eval(b"NS.SetLinkString")(key)
    net.run(5)
    ahmet = Client(net, "Ahmet", "Yilmaz", "Alfa", alfa, key=key)
    net.run(30)
    # Ahmet çıkar; Banu ve Ayse ondan sonra gelir
    net.clients.remove(ahmet)
    for ch in net.channels.values():
        ch["members"].discard(ahmet)
    for c in (ali, berk):
        _set_member(ali, 3, online=False)
    banu = Client(net, "Banu", "Er", "Beta", BETA, key=key)
    ayse = Client(net, "Ayse", "Demir", "Alfa", alfa, key=key)
    for c in (ali, ayse):
        _set_member(c, 3, online=False)
        c.g.Fire(b"GUILD_ROSTER_UPDATE")
    net.run(40)
    mark = len(net.sent)
    net.run(60)
    assert not _sync_sent(net, b"U", mark), "pencere kapalıyken mesaj gitmemeli"
    banu.g.NS.RosterWindow.Show()
    banu.g.GuildCircleRoster.offline.checked = True
    click(banu.g.GuildCircleRoster.offline)
    net.run(40)
    def marks(c):
        return {r.member.key.decode(): bool(r.mark.shown) for r in c.g.GuildCircleRoster.rows.values() if r.shown and r.member}
    assert marks(banu) == {"Ali": True, "Ayse": True, "Ahmet": True, "Veli": False, "Berk": True, "Banu": True}, marks(banu)
    assert banu.g.GuildCircleRoster.status.text == b"", "her şey yolundayken alt satır boş"
    ayse.g.NS.RosterWindow.Show()
    assert ayse.g.NS.Members.HasAddon(b"AL", b"Ahmet") and not ayse.g.NS.Members.HasAddon(b"AL", b"Veli")
    sent = _sync_sent(net, b"U", mark)
    assert len(sent) <= 8, sent
    # yarım saatten sık sorulmaz
    net.run(30)
    mark = len(net.sent)
    net.run(600)
    assert not _sync_sent(net, b"U", mark)
    # üye olmayan biri kimseyi işaretleyemez; listede olmayan ad kaydedilmez
    banu.g.NS.OnPayload(b"GCircleS", b"v1|U|AL|+|Veli", b"Hirsiz Kisi")
    banu.g.NS.OnPayload(b"GCircleS", b"v1|U|AL|+|Hirsiz", b"Ali Kaya")
    assert not banu.g.NS.Members.HasAddon(b"AL", b"Veli") and not banu.g.NS.Members.HasAddon(b"AL", b"Hirsiz")
    # kayıt kalıcı; uzun süre görülmeyen düşer
    db = dump_db(banu)
    net.clients.remove(banu)
    for ch in net.channels.values():
        ch["members"].discard(banu)
    again = Client(net, "Banu", "Er", "Beta", BETA, saved=db)
    assert again.g.NS.Members.HasAddon(b"AL", b"Ahmet")
    net.now += 31 * 86400
    assert not again.g.NS.Members.HasAddon(b"AL", b"Ahmet")


def dump_db(c):
    """Oturum kapanırken yazılan kayıt dosyası gibi: GuildCircleDB'nin Lua metni."""
    return c.L.eval(b"""(function()
        local function ser(v)
            if type(v) ~= "table" then return type(v) == "string" and string.format("%q", v) or tostring(v) end
            local t = {}
            for k, x in pairs(v) do t[#t + 1] = "[" .. ser(k) .. "]=" .. ser(x) end
            return "{" .. table.concat(t, ",") .. "}"
        end
        return ser(GuildCircleDB) end)()""")


def test_members_saved(net):
    """Son liste kaydedilir: girişte hemen görünür, arkada yenilenir, ayrılınca silinir."""
    names = [f"Uye{i:03d} Soyadi" for i in range(119)]
    ali, berk = Client(net, "Ali", "Kaya", "Alfa", roster_of("Ali Kaya", *names)), Client(net, "Berk", "Can", "Beta", BETA)
    for i in range(1, 121):
        _set_member(ali, i, online=i <= 10, zone="Ironforge")
    net.run(6)
    key = ali.L.eval(b'NS.Link.CreateFromText("Alfa=AL\\nBeta=BE")')
    ali.L.eval(b"NS.SetLinkString")(key)
    berk.L.eval(b"NS.SetLinkString")(key)
    net.run(40)
    berk.g.NS.RosterWindow.Show()
    berk.g.NS.Members.WantOffline(True)
    net.run(60)
    offline = lambda c: berk2.L.eval(b'(function() local l, d = NS.Members.Offline("AL") return #l, d end)()')
    db = dump_db(berk)
    assert b"gizli" not in db, "notlar kaydedilmemeli"
    def gone(c):
        net.clients.remove(c)
        for ch in net.channels.values():
            ch["members"].discard(c)
    def login(saved):
        c = Client(net, "Berk", "Can", "Beta", BETA, saved=saved)
        net.run(1)
        c.g.NS.RosterWindow.Show()
        return c, c.g.GuildCircleRoster
    gone(berk)

    # hemen yeniden giriş: kanala bağlanmadan liste görünür, bütün liste yeniden istenmez
    mark = len(net.sent)
    berk2, f = login(db)
    assert f.tabs[2].text == b"AL 10/120", f.tabs[2].text
    assert offline(berk2) == (110, True)
    assert "Son bilinen liste, yenileniyor: AL" in f.status.text.decode(), f.status.text.decode()
    berk2.g.NS.Members.WantOffline(True)
    net.run(40)
    assert not berk2.g.NS.Members.Get(b"AL").old and "Son bilinen" not in f.status.text.decode()
    assert not _sync_sent(net, b"V", mark), "taze kayıt varken bütün liste yeniden istenmemeli"
    gone(berk2)

    # ertesi gün, Alfa'dan kimse yokken: kimse çevrimiçi görünmez, hepsi çevrimdışılarda
    for i in range(1, 121):
        _set_member(ali, i, online=False)
    net.clients.remove(ali)
    net.now += 86400
    berk2, f = login(db)
    assert f.tabs[2].text == b"AL ?/120", f.tabs[2].text
    assert offline(berk2)[0] == 120
    assert not any(b"AL" == r[0] for r in _rows(berk2) if len(r) and isinstance(r[0], bytes))
    net.run(40)
    assert "1 gün önce" in f.status.text.decode() and "kutuyu işaretle" in f.status.text.decode(), f.status.text.decode()

    # Ali döner, bu arada biri guildden ayrılmış: yenilenince eski üye kalmaz
    net.clients.append(ali)
    roster = ali.g.CFG.roster
    roster[120] = None
    _set_member(ali, 1, online=True)
    ali.g.Fire(b"GUILD_ROSTER_UPDATE")
    berk2.g.NS.Members.WantOffline(True)
    net.run(200)
    assert f.tabs[2].text == b"AL 1/119", f.tabs[2].text
    assert offline(berk2) == (118, True), offline(berk2)
    assert b"Uye118" not in dump_db(berk2)

    # sohbetten ayrılınca kayıt silinir
    berk2.g.NS.LeaveLink()
    assert berk2.g.GuildCircleDB.members is None


def test_members_big_guild(net):
    names = [f"Uye{i:04d} Soyadi" for i in range(999)]
    ali, berk = Client(net, "Ali", "Kaya", "Alfa", roster_of("Ali Kaya", *names)), Client(net, "Berk", "Can", "Beta", BETA)
    for i in range(1, 1001):
        _set_member(ali, i, online=i <= 300, rank=i % 6, zone=f"Uzun Bolge Adi {i % 40}")
    net.run(6)
    key = ali.L.eval(b'NS.Link.CreateFromText("Alfa=AL\\nBeta=BE")')
    ali.L.eval(b"NS.SetLinkString")(key)
    berk.L.eval(b"NS.SetLinkString")(key)
    net.run(60)
    mark, t0 = len(net.sent), net.now
    berk.g.NS.RosterWindow.Show()
    while isinstance(berk.g.NS.Members.Get(b"AL"), tuple) and net.now - t0 < 60:
        net.run(0.5)
        assert "alınamıyor" not in berk.g.GuildCircleRoster.status.text.decode(), "liste yoldayken erken pes etmemeli"
    print(f"      300 cevrimici: {len(net.sent) - mark} mesaj, {net.now - t0:.0f} sn")
    d = berk.g.NS.Members.Get(b"AL")
    assert len(list(d.list.values())) == 300 and d.total == 1000
    f = berk.g.GuildCircleRoster
    assert len(_rows(berk)) == 18 and f.bar.shown
    for _ in range(200):
        f.list.scripts.OnMouseWheel(f.list, -1)
    assert len(_rows(berk)) == 18 and "Uye0298" in _rows(berk)[-1][1]
    # kaydırma çubuğu: 324 piksel, tepesi 1000'de, ölçek 0.5 (imleç ekran pikselinde)
    bar = f.bar
    berk.L.execute(b"""DOWN, CY = true, 0
        IsMouseButtonDown = function() return DOWN end
        GetCursorPosition = function() return 0, CY end
        GuildCircleRoster.bar.GetTop = function() return 1000 end
        GuildCircleRoster.bar.GetEffectiveScale = function() return 0.5 end""")
    def at(depth):
        berk.g.CY = (1000 - depth) * 0.5
    first = lambda: _rows(berk)[0][1]
    before = first()
    at(320)
    bar.scripts.OnMouseDown(bar, b"LeftButton")
    assert first() == before, "tutamaca basmak listeyi zıplatmamalı"
    at(-500)
    net.run(0.1)
    assert "Ali Kaya" in first(), "en üste sürüklenmeli"
    at(5000)
    net.run(0.1)
    assert "Uye0298" in _rows(berk)[-1][1]
    berk.g.DOWN = False
    bar.scripts.OnMouseUp(bar, b"LeftButton")
    at(0)
    net.run(0.1)
    assert "Uye0298" in _rows(berk)[-1][1] and bar.scripts.OnUpdate is None, "bırakınca durmalı"
    berk.g.DOWN = True
    at(162)
    bar.scripts.OnMouseDown(bar, b"LeftButton")
    assert "Uye0139" in first(), first()  # Ali, Berk, Uye0000...: 142. satır
    berk.g.NS.RosterWindow.Hide()
    bar.scripts.OnHide(bar)
    assert bar.scripts.OnUpdate is None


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
    net.run(3)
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
    net.run(3)
    assert berk.g.NS.db.mode == b"popout" and pop.shown
    assert any("ayrı pencereye" in p for p in berk.prints())
    # başka bir yoldan yok olduysa: ilk mesajda pencereye geçilir, mesaj kaybolmaz
    click(pop.toTab)
    berk.lua("(function() CHATNAMES[3] = '' end)()")
    ali.slash("GUILDCIRCLECHAT", "kayip olmasin")
    net.run(3)
    assert berk.g.NS.db.mode == b"popout" and pop.shown
    assert sum("kayip olmasin" in l for l in berk.popout_lines()) == 1
    assert not any("kayip olmasin" in l.decode() for l in berk.g.ChatFrame1.lines.values()), "ana sohbete düşmemeli"


def _login_in_tab_mode(net, tab_id=3):
    """setup_pair istemcisini, sekme modunda çıkış yapmış gibi yeniden girişe sokar (bağlantı 5 sn sonra kurulur)."""
    ali, berk, _ = setup_pair(net)
    link = berk.g.NS.db.linkString
    old = berk
    net.clients.remove(old)
    for ch in net.channels.values():
        ch["members"].discard(old)
    new = Client(net, old.name, old.surname, old.g.CFG.guild.decode(), [r[1].decode() for r in old.g.CFG.roster.values()])
    db = new.g.NS.db
    db.linkString, db.mode, db.tabID, db.onboarded = link, b"tab", tab_id, True
    db.tabName = b"GuildCircle"
    return ali, new


def test_tab_mode_survives_login(net):
    """Blizzard girişte, bilgisi henüz gelmemiş pencereler için FCF_Close çağırır; bu 'sekme kapatıldı' değildir."""
    ali, berk = _login_in_tab_mode(net)
    berk.g.FCF_Close(berk.g.ChatFrame3)
    assert berk.g.NS.db.mode == b"tab", "girişteki FCF_Close pencereye geçirmemeli"
    assert berk.lua("HOOKS.FCF_Close") is None, "Blizzard sohbet koduna taint bulaştırır"
    net.run(7)   # bağlantı kuruldu, sekme hâlâ yok
    ali.slash("GUILDCIRCLECHAT", "erken")
    net.run(1.5)
    assert berk.g.NS.db.mode == b"tab"
    berk.lua("(function() CHATNAMES[3] = 'GuildCircle' end)()")
    net.run(2)
    assert berk.g.NS.db.mode == b"tab" and berk.g.OPENED_WINDOWS is None
    assert berk.g.GuildCirclePopOut is None or not berk.g.GuildCirclePopOut.shown
    ali.slash("GUILDCIRCLECHAT", "sonra")
    net.run(1.5)
    lines = [l.decode() for l in berk.g.ChatFrame3.lines.values()]
    assert sum("erken" in l for l in lines) == 1 and sum("sonra" in l for l in lines) == 1, lines


def test_tab_mode_on_other_character(net):
    """Ayar hesap genelinde, sohbet pencereleri karaktere özel: sekmesi olmayan karakterde sekme açılır."""
    ali, berk = _login_in_tab_mode(net, tab_id=1)   # 1 = bu karakterde General
    ali.slash("GUILDCIRCLECHAT", "x")
    net.run(20)
    assert berk.g.NS.db.mode == b"tab" and berk.g.OPENED_WINDOWS == 1 and berk.g.NS.db.tabID == 3
    ali.slash("GUILDCIRCLECHAT", "merhaba")
    net.run(1.5)
    assert sum("merhaba" in l.decode() for l in berk.g.ChatFrame3.lines.values()) == 1
    assert not any("merhaba" in l.decode() for l in berk.g.ChatFrame1.lines.values()), "General'a yazılmamalı"
    # yeniden adlandırılan sekme bizim kalır
    berk.lua("(function() CHATNAMES[3] = 'Ortak Oda' end)()")
    net.run(5)
    assert berk.g.NS.db.mode == b"tab" and berk.g.NS.db.tabID == 3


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
    assert header.text == "GuildCircle:".encode(), "tür seçilmeden başlık değişmemeli"
    eb.chatType = b"GUILD"
    eb.SetText(eb, b"")
    eb.UpdateHeader(eb)
    assert header.text == b"Say:"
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


def test_gc_switches_chat_box(net):
    """"/gc " yazınca sohbet kutusu "/g" gibi GuildCircle'a döner ve orada kalır."""
    ali, berk, _ = setup_pair(net)
    eb = berk.lua('MakeEditBox("ChatFrame1EditBox")')
    berk.L.execute(b"ChatTypeInfo = { SAY = { sticky = 1 }, GUILD = { sticky = 1 }, YELL = { sticky = 0 } }")
    header = berk.g.ChatFrame1EditBoxHeader
    reg = berk.g.EventRegistry
    fire = lambda e: reg.TriggerEvent(reg, b"ChatFrame.OnEditBox" + e, eb)

    def type_(text):
        eb.SetText(eb, b(text))
        eb.scripts.OnChar(eb, b(text[-1:]))

    def pick(chat_type):        # Blizzard'ın "/s " işlemesi
        type_("/")
        eb.chatType = chat_type
        eb.SetText(eb, b"")
        eb.UpdateHeader(eb)

    def enter():
        fire(b"PreSendText")
        left = eb.text
        if eb.chatType != b"YELL":
            eb.sticky = eb.chatType
        escape()
        return left

    def escape():
        eb.chatType = eb.sticky
        eb.SetText(eb, b"")
        fire(b"FocusLost")

    def opened():               # kutu açılınca yazan başlık
        header.text = b"Say:"
        fire(b"FocusGained")
        return header.text
    GC = b"GuildCircle:"

    assert opened() == b"Say:"
    type_("/gc")
    assert eb.text == b"/gc" and header.text == b"Say:"
    type_("/gc ")
    assert eb.text == b"" and header.text == GC
    escape()
    assert opened() == b"Say:", "göndermeden vazgeçilince eskisi kalır"
    type_("/gc ")
    type_("kutudan selam")
    assert enter() == b""
    net.run(1.5)
    assert any("kutudan selam" in l for l in ali.popout_lines())
    # sonraki açılışta da GuildCircle; komutlar ve /y bunu bozmaz
    assert opened() == GC
    type_("/dance")
    eb.SetText(eb, b"")
    enter()
    assert opened() == GC
    pick(b"YELL")
    type_("bagir")
    assert enter() == b"bagir"
    assert opened() == GC
    # yalnız "/" ya da "/g" yazmak başlığı değiştirmez; silinince mesaj yine ortak sohbete gider
    for part in ("/", "/g"):
        type_(part)
        eb.UpdateHeader(eb)
        assert header.text == GC
    type_("g")
    net.run(0.1)
    type_("vazgectim")
    net.run(1)
    assert header.text == GC and enter() == b""
    net.run(1.5)
    assert any("vazgectim" in l for l in ali.popout_lines())
    assert opened() == GC
    # /s ya da /g ile yazınca Blizzard'a döner (tür zaten SAY olsa bile)
    pick(b"SAY")
    assert header.text == b"Say:"
    type_("normal")
    assert enter() == b"normal"
    assert opened() == b"Say:"
    # yapıştırılan metin; yarım kalan mesaja dönünce GuildCircle'da kalır
    type_("/GC yarim mesaj")
    assert eb.text == b"yarim mesaj" and header.text == GC
    fire(b"FocusLost")
    assert opened() == GC
    assert enter() == b""
    net.run(1.5)
    assert any("yarim mesaj" in l for l in ali.popout_lines())
    # sohbetten ayrılınca kutu serbest
    berk.g.NS.LeaveLink()
    assert opened() == b"Say:"
    type_("/gc ")
    assert eb.text == b"/gc " and enter() == b"/gc "
    # tek başına /gc pencereyi açar
    ali.g.NS.Main.Hide()
    ali.slash("GUILDCIRCLECHAT", "")
    assert ali.g.GuildCircleMain.shown
    assert ali.g.SLASH_GUILDCIRCLECHAT1 == b"/gc" and ali.g.SLASH_GUILDCIRCLE1 == b"/guildcircle"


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
    assert w.credit.text == b"GuildCircle 1.2.3, made by |cffffd100RuiDev (Rui Drui)|r", w.credit.text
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
