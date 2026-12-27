"""Missho:M の通信の試験。スマホの役を Python が行い、link-trial（試験用の入れ物）に外からつなぐ。

別の言語で書いた相手と話が合うかを確かめる。先に mac/ で swift build を実行しておく。
この Mac の中だけで動き、本物の登録・証明書・クリップボードには触れない。
"""
import base64
import hashlib
import hmac
import json
import os
import pathlib
import queue
import socket
import ssl
import struct
import subprocess
import tempfile
import threading
import time
import unittest
import urllib.parse

TRIAL = os.environ.get("LINK_TRIAL") or pathlib.Path(__file__).parents[1] / ".build/debug/link-trial"
LABEL = b"missho-link-v2"
VERSION = 2
HELLO, CHALLENGE, PROOF, REFUSED, PING, PONG, COPY, RECEIVED, REQUEST, NEW_KEY, PHONE_NAME, REGISTERED, RULES = range(1, 14)
TAKEN, OLD, FAILED, EXPIRED, TOO_LARGE = range(5)
LINK, REGISTER = 0, 1
BAD_VERSION, NOT_REGISTERED, WRONG_PROOF, CLOSED, CANNOT_SAVE = range(1, 6)
CONNECTED, ENDED = "スマホがつながりました", "スマホとの接続が切れました"


def make_proof(key, role, cert_hash, hello, challenge):
    return hmac.digest(key, LABEL + b"|" + role + b"|" + cert_hash + hello + challenge, "sha256")


def make_hello(nonce=b"n" * 32, number=b"1" * 16, purpose=LINK, versions=(VERSION, VERSION)):
    return bytes([*versions, purpose]) + nonce + number


def refusal(reason):
    return REFUSED, bytes([reason, VERSION, VERSION])


# 登録済みのスマホ（番号: 鍵）。鍵は試験用のダミー
KEYS = {b"1" * 16: b"dummy-key-1".ljust(32, b"."), b"2" * 16: b"dummy-key-2".ljust(32, b"."),
        b"a" * 16: b"dummy-key-a".ljust(32, b"."), b"b" * 16: b"dummy-key-b".ljust(32, b".")}


def write_phones(folder):
    phones = [{"number": base64.b64encode(number).decode(), "key": base64.b64encode(key).decode(),
               "name": f"スマホ{number[:1].decode()}", "added": "2026-01-01T00:00:00Z"} for number, key in KEYS.items()]
    pathlib.Path(folder, "phones.json").write_text(json.dumps(phones))


def send(phone, kind, payload=b""):
    phone.sendall(struct.pack(">IB", len(payload), kind) + payload)


def exactly(phone, size):
    data = b""
    while len(data) < size:
        part = phone.recv(size - len(data))
        if not part:
            raise EOFError
        data += part
    return data


def receive(phone):
    size, kind = struct.unpack(">IB", exactly(phone, 5))
    return kind, exactly(phone, size)


class LinkCase(unittest.TestCase):
    options = ()

    @classmethod
    def setUpClass(cls):
        cls.folder = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.folder.cleanup)
        cls.addClassCleanup(lambda: cls.finish(cls.mac))
        write_phones(cls.folder.name)
        cls.launch()

    @classmethod
    def launch(cls):
        cls.lines, cls.arrived = [], queue.Queue()
        cls.mac = subprocess.Popen(
            [TRIAL, cls.folder.name, "0", *cls.options], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        threading.Thread(target=cls.collect, args=(cls.mac, cls.lines, cls.arrived), daemon=True).start()
        threading.Thread(target=cls.follow, args=(cls.mac, cls.lines, pathlib.Path(cls.folder.name, "log")),
                         daemon=True).start()
        while not (line := cls.arrived.get(timeout=15)).startswith("待ち受け: "):
            pass
        cls.address = "127.0.0.1", int(line.split()[1])

    @classmethod
    def finish(cls, mac):
        mac.terminate()
        mac.wait(5)
        mac.stdin.close()
        mac.stdout.close()

    @classmethod
    def collect(cls, mac, lines, arrived):
        for line in mac.stdout:
            lines.append(line.rstrip("\n"))
            arrived.put(line)

    @classmethod
    def follow(cls, mac, lines, log):
        """記録のファイルに足された行を、日時を除いて集める。"""
        place = log.stat().st_size if log.exists() else 0
        while mac.poll() is None:
            if log.exists():
                with open(log, "rb") as f:
                    f.seek(place)
                    new = f.read()
                whole = new[:new.rfind(b"\n") + 1]
                place += len(whole)
                lines += [line[20:] for line in whole.decode().splitlines()]
            time.sleep(0.005)

    def setUp(self):
        time.sleep(0.05)  # 前の試験の後始末の記録が、混ざらないように
        self.start = len(self.lines)

    def tell_mac(self, command):
        self.mac.stdin.write(command + "\n")
        self.mac.stdin.flush()

    def wait(self, text, times=1):
        """この試験の間に、text の入った記録が times 回以上出るのを待つ。"""
        limit = time.monotonic() + 5
        while sum(text in line for line in self.lines[self.start:]) < times:
            self.assertLess(time.monotonic(), limit, (text, self.lines[self.start:]))
            time.sleep(0.01)

    def raw(self):
        raw = socket.create_connection(self.address, timeout=5)
        self.addCleanup(raw.close)
        return raw

    def dial(self, version=None):
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        context.check_hostname, context.verify_mode = False, ssl.CERT_NONE
        if version:
            context.maximum_version = version
        phone = context.wrap_socket(self.raw())
        self.addCleanup(phone.close)
        return phone

    def greet(self, phone, key=None, role=b"phone", cert_hash=None, number=b"1" * 16, changed=None, purpose=LINK):
        """スマホ側の手順。Mac の返事と、来るはずの値を返す。changed は、送ったあとで書き換えられた番号。"""
        cert_hash = cert_hash or hashlib.sha256(phone.getpeercert(True)).digest()
        nonce, key = os.urandom(32), key or KEYS[number]
        send(phone, HELLO, make_hello(nonce, changed or number, purpose))
        kind, theirs = receive(phone)
        self.assertEqual((kind, len(theirs), theirs[0]), (CHALLENGE, 33, VERSION))
        mine = make_hello(nonce, number, purpose)
        send(phone, PROOF, make_proof(key, role, cert_hash, mine, theirs))
        return *receive(phone), make_proof(key, b"mac", cert_hash, mine, theirs)

    def connected(self, **options):
        phone = self.dial()
        kind, answer, expected = self.greet(phone, **options)
        self.assertEqual((kind, answer), (PROOF, expected))
        self.rules = self.given_rules(phone)
        return phone

    def given_rules(self, phone):
        """Mac から伝えられた設定。"""
        kind, payload = receive(phone)
        self.assertEqual(kind, RULES)
        return json.loads(payload)

    def ping(self, phone):
        send(phone, PING)
        self.assertEqual(receive(phone), (PONG, b""))

    def assert_closed(self, phone):
        with self.assertRaises((ConnectionError, ssl.SSLError, EOFError)):  # 時間切れは「閉じた」に数えない
            receive(phone)


class TestLink(LinkCase):
    def test_right_key_connects_and_pings(self):
        phone = self.connected()
        self.assertEqual(phone.version(), "TLSv1.3")
        self.ping(phone)

    def test_unfinished_and_joined_data(self):
        """ばらばらに届いても、まとめて届いても、同じように読める"""
        phone = self.connected()
        for byte in struct.pack(">IB", 0, PING):
            phone.sendall(bytes([byte]))
            time.sleep(0.01)
        self.assertEqual(receive(phone), (PONG, b""))
        phone.sendall(struct.pack(">IB", 0, PING) * 3)
        for _ in range(3):
            self.assertEqual(receive(phone), (PONG, b""))

    def test_largest_is_read_and_larger_refused(self):
        phone = self.connected()
        send(phone, COPY, struct.pack(">II", 1, 0) + b"x" * 1_000_000)
        self.assertEqual(receive(phone), (RECEIVED, struct.pack(">IB", 1, TAKEN)))
        phone = self.connected()
        phone.sendall(struct.pack(">IB", 1_000_009, COPY))
        self.assert_closed(phone)

    def test_unknown_kind_closes(self):
        phone = self.connected()
        send(phone, 99)
        self.assert_closed(phone)

    def test_wrong_key_refused(self):
        for _ in range(15):  # REFUSED が届く前に切れることがないか、くり返して確かめる
            phone = self.dial()
            self.assertEqual(self.greet(phone, b"k" * 32)[:2], refusal(WRONG_PROOF))
            self.assert_closed(phone)
        self.assertNotIn(CONNECTED, self.lines[self.start:])

    def test_relayed_through_other_certificate_refused(self):
        """間に割り込んだ偽物（証明書が違う）が値を中継しても通らない"""
        self.assertEqual(self.greet(self.dial(), cert_hash=b"x" * 32)[0], REFUSED)

    def test_role_is_bound(self):
        """Mac 用の計算値を、スマホの値として使えない"""
        self.assertEqual(self.greet(self.dial(), role=b"mac")[0], REFUSED)

    def test_changed_number_refused(self):
        """途中で番号だけ書き換えられたら通らない"""
        self.assertEqual(self.greet(self.dial(), changed=b"2" * 16)[0], REFUSED)

    def test_same_proof_not_reusable(self):
        """一度通った値を、次の接続でそのまま送っても通らない"""
        sent, kinds = None, []
        for _ in range(2):
            phone = self.dial()
            send(phone, HELLO, make_hello())
            theirs = receive(phone)[1]
            sent = sent or make_proof(
                KEYS[b"1" * 16], b"phone", hashlib.sha256(phone.getpeercert(True)).digest(), make_hello(), theirs)
            send(phone, PROOF, sent)
            kinds.append(receive(phone)[0])
        self.assertEqual(kinds, [PROOF, REFUSED])

    def test_nothing_works_before_check(self):
        for kind, payload in ((PING, b""), (COPY, b"\0" * 8 + b"x"), (REQUEST, b""), (PHONE_NAME, b"x"),
                              (HELLO, make_hello()[:-1]), (HELLO, b""), (HELLO, make_hello(purpose=9)),
                              (HELLO, make_hello(versions=(3, 1)))):
            phone = self.dial()
            send(phone, kind, payload)
            self.assert_closed(phone)
        self.assertFalse([line for line in self.lines[self.start:] if "受信しました" in line])

    def test_large_data_before_check_refused(self):
        phone = self.dial()
        phone.sendall(struct.pack(">IB", 65, HELLO))
        self.assert_closed(phone)

    def test_old_tls_refused(self):
        with self.assertRaises((ssl.SSLError, ConnectionError)):
            self.dial(ssl.TLSVersion.TLSv1_2)

    def test_not_tls_refused(self):
        raw = self.raw()
        raw.sendall(b"GET / HTTP/1.0\r\n\r\n")
        try:
            while raw.recv(1024):  # 断りの知らせのあと、閉じる
                pass
        except ConnectionError:
            pass

    def test_new_connection_replaces_old(self):
        old = self.connected()
        new = self.connected()
        self.assert_closed(old)
        self.wait(ENDED)
        self.ping(new)
        # 古いほうの後始末で、新しいほうの登録を消していなければ、3本目も入れ替わる
        self.ping(self.connected())
        self.assert_closed(new)

    def test_two_phones_stay_connected(self):
        """番号の違うスマホは、互いの接続を切らない。片方が切れても、もう片方は残る"""
        a, b = self.connected(number=b"a" * 16), self.connected(number=b"b" * 16)
        self.ping(a)
        self.ping(b)
        a.close()
        self.wait(ENDED)
        self.ping(b)

    def test_other_versions_refused_with_range(self):
        """版が合わなければ、理由と Mac の版を返す。最初の版（範囲を伝えなかった）にも返す"""
        for hello in (make_hello(versions=(1, 1)), make_hello(versions=(3, 4)), bytes([3, 4]) + b"x" * 40, b"n" * 48):
            phone = self.dial()
            send(phone, HELLO, hello)
            self.assertEqual(receive(phone), refusal(BAD_VERSION))
            self.assert_closed(phone)

    def test_wider_range_is_accepted(self):
        phone = self.dial()
        send(phone, HELLO, make_hello(versions=(1, 9)))
        self.assertEqual(receive(phone)[0], CHALLENGE)

    def test_unknown_phone_refused(self):
        phone = self.dial()
        send(phone, HELLO, make_hello(number=b"z" * 16))
        self.assertEqual(receive(phone), refusal(NOT_REGISTERED))
        self.assert_closed(phone)

    def test_key_of_other_phone_refused(self):
        self.assertEqual(self.greet(self.dial(), key=KEYS[b"a" * 16])[:2], refusal(WRONG_PROOF))


class TestLimits(LinkCase):
    options = "confirm=0.6", "idle=1.5"

    def test_stuck_connection_is_cut_and_does_not_block_others(self):
        stuck, silent = self.raw(), self.dial()  # TLS を始めない接続と、始めたまま黙る接続
        self.ping(self.connected())
        self.assertEqual(stuck.recv(1), b"")
        self.assert_closed(silent)

    def test_confirmed_connection_outlives_limit_until_silent(self):
        phone = self.connected()
        for _ in range(3):  # 相手の確認の期限も、黙ってよい時間も、合計では過ぎている
            time.sleep(0.8)
            self.ping(phone)
        began = time.monotonic()
        self.assert_closed(phone)
        self.assertGreater(time.monotonic() - began, 1.2)


class TestRate(LinkCase):
    options = ("rate=3",)

    def test_too_many_connections_are_closed_before_tls(self):
        """断る相手には、証明書も見せない"""
        for _ in range(3):
            self.connected()
        for _ in range(3):
            with self.assertRaises((ssl.SSLError, ConnectionError)):
                self.dial()
        self.wait("回数の上限を超えたので拒否しました")
        time.sleep(0.1)
        self.assertEqual(sum("回数の上限" in line for line in self.lines), 1)  # 同じ理由の記録は1分に1回


class CopyCase(LinkCase):
    """クリップボードの状態が次の試験に残らないよう、1件ごとに Mac 役を起こし直す。"""
    options = ("settle=0",)

    @classmethod
    def setUpClass(cls):
        pass

    def setUp(self):
        type(self).folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        try:
            write_phones(self.folder.name)
            self.launch()
        finally:
            self.addCleanup(self.finish, self.mac)
        self.start = 0

    def mac_copy(self, text):
        self.tell_mac("copy " + json.dumps(text))

    def content(self):
        before = len(self.lines)
        self.tell_mac("show")
        limit = time.monotonic() + 5
        while not (found := [line for line in self.lines[before:] if line.startswith("中身: ")]):
            self.assertLess(time.monotonic(), limit)
            time.sleep(0.005)
        return found[0].split(" ", 2)[2]

    def request(self, phone):
        send(phone, REQUEST)

    def set_rules(self, lifetime=120, size=1_000_000):
        self.tell_mac(f"rules {lifetime} {size}")

    def ready(self, **options):
        phone = self.connected(**options)
        self.request(phone)
        return phone

    def copy(self, phone, text, age=0, number=7):
        """スマホのコピーを送り、(番号, 結果) を返す。"""
        data = text if isinstance(text, bytes) else text.encode()
        send(phone, COPY, struct.pack(">II", number, age) + data)
        kind, payload = receive(phone)
        self.assertEqual(kind, RECEIVED)
        return struct.unpack(">IB", payload)

    def given(self, phone, result=TAKEN):
        """届いたコピーの (文章, 何ミリ秒前か)。result を返事として返す（None なら返さない）。"""
        kind, payload = receive(phone)
        self.assertEqual(kind, COPY)
        number, age = struct.unpack(">II", payload[:8])
        if result is not None:
            send(phone, RECEIVED, struct.pack(">IB", number, result))
        return payload[8:].decode(), age

    def assert_nothing(self, phone):
        """何も渡されない。ここまでの処理が済んだあとの生存確認の返事が、先に来ることで確かめる。"""
        self.ping(phone)  # 前に送ったものを、Mac が読み終えた
        time.sleep(0.12)  # 見回り（0.05秒ごと）が2回は通る
        before = len(self.lines)
        self.tell_mac("sync")
        limit = time.monotonic() + 5
        while "済んだ" not in self.lines[before:]:
            self.assertLess(time.monotonic(), limit)
            time.sleep(0.005)
        self.ping(phone)


class TestPhoneToMac(CopyCase):
    def test_copy_is_put_and_answered(self):
        text = "こんにちは😀\n2行目"
        phone = self.ready()
        self.assertEqual(self.copy(phone, text, number=42), (42, TAKEN))
        self.assertEqual(self.content(), '"こんにちは😀\\n2行目"')
        self.wait(f"受信しました({len(text)}文字・スマホ)")
        self.assert_nothing(phone)  # 送り返さない

    def test_outside_rules_refused(self):
        """スマホの不具合や、設定を変えた瞬間のすれ違いのために、Mac でも確かめる"""
        phone = self.connected()
        self.assertEqual(self.copy(phone, "x", age=130_000)[1], EXPIRED)
        self.assertEqual(self.copy(phone, "x", age=119_000)[1], TAKEN)
        self.set_rules(0, 100_000)
        self.assertEqual(self.given_rules(phone), {"lifetime_ms": 0, "max_bytes": 100_000})
        self.assertEqual(self.copy(phone, b"y" * 100_001)[1], TOO_LARGE)
        self.assertEqual(self.content(), '"x"')
        self.assertEqual(self.copy(phone, "z", age=0)[1], TAKEN)

    def test_older_than_mac_copy_refused(self):
        phone = self.connected()
        self.mac_copy("mac")
        self.assertEqual(self.content(), '"mac"')
        self.assertEqual(self.copy(phone, "old", age=60_000)[1], OLD)
        self.assertEqual(self.content(), '"mac"')
        self.tell_mac("advance 100")
        self.content()  # 時計が進むのを待つ
        self.assertEqual(self.copy(phone, "new", age=60_000)[1], TAKEN)

    def test_write_failure_reported(self):
        self.tell_mac("broken on")
        self.assertEqual(self.copy(self.connected(), "x")[1], FAILED)

    def test_broken_text_closes(self):
        for payload in (b"0" * 7, b"0" * 8, b"0" * 8 + b"\xff"):
            phone = self.connected()
            send(phone, COPY, payload)
            self.assert_closed(phone)
        self.assertEqual(self.content(), '"before"')


class TestMacToPhone(CopyCase):
    def test_mac_copy_goes_to_connected_phone(self):
        phone = self.ready()
        self.assert_nothing(phone)
        for text in ("こんにちは😀\n2行目", "次"):
            self.mac_copy(text)
            got, age = self.given(phone)
            self.assertEqual(got, text)
            self.assertLess(age, 2000)
        self.assert_nothing(phone)
        self.wait("送信しました(1文字・スマホ・自動)")
        self.assertNotIn("こんにちは", "\n".join(self.lines))

    def test_nothing_before_request(self):
        phone = self.connected()
        self.mac_copy("x")
        self.assert_nothing(phone)
        self.request(phone)
        self.assertEqual(self.given(phone)[0], "x")

    def test_lifetime(self):
        self.mac_copy("90秒前")
        self.content()
        time.sleep(0.12)
        self.tell_mac("advance 90")
        self.set_rules(60)
        phone = self.ready()
        self.assertEqual(self.rules["lifetime_ms"], 60_000)
        self.assert_nothing(phone)
        self.set_rules(0)  # つないだまま変えると、すぐ伝わる
        self.assertEqual(self.given_rules(phone)["lifetime_ms"], 0)
        self.assertGreaterEqual(self.given(phone)[1], 90_000)

    def test_size(self):
        phone = self.ready()
        self.assertEqual(self.rules, {"lifetime_ms": 120_000, "max_bytes": 1_000_000})
        self.set_rules(120, 100_000)
        self.assertEqual(self.given_rules(phone)["max_bytes"], 100_000)
        self.tell_mac("large 100001")
        self.assert_nothing(phone)
        self.tell_mac("send")
        self.wait("送る: tooLarge(100001)")
        self.set_rules(120, 9_000_000)  # 上限を超えた分は、上限にする
        self.assertEqual(self.given_rules(phone)["max_bytes"], 1_000_000)
        self.assertEqual(len(self.given(phone)[0]), 100_001)

    def test_delivered_only_once_even_after_reconnect(self):
        for result in (TAKEN, OLD, FAILED):
            phone = self.ready()
            self.assert_nothing(phone)
            self.mac_copy(f"{result}")
            self.assertEqual(self.given(phone, result)[0], f"{result}")
            self.assert_nothing(phone)
        self.assert_nothing(self.ready())

    def test_phone_copy_goes_only_to_other_phone(self):
        a, b = self.ready(number=b"a" * 16), self.ready(number=b"b" * 16)
        self.assert_nothing(b)
        self.assertEqual(self.copy(a, "aから", age=5000)[1], TAKEN)
        got, age = self.given(b)
        self.assertEqual(got, "aから")
        self.assertGreaterEqual(age, 5000)
        self.assert_nothing(a)
        self.assert_nothing(b)

    def test_not_given(self):
        phone = self.ready()
        self.tell_mac("secret on")
        self.mac_copy("password")
        self.assert_nothing(phone)
        self.assertEqual(sum("共有しないで" in line for line in self.lines), 1)
        self.tell_mac("secret off")
        for command in ('copy ""', 'copy " \\n"', "large 1000001"):
            self.tell_mac(command)
            self.assert_nothing(phone)
        self.tell_mac("autosend off")
        self.mac_copy("オフ")
        self.assert_nothing(phone)

    def test_unreadable_clipboard_is_not_given_up(self):
        phone = self.ready()
        self.tell_mac("unreadable on")
        self.mac_copy("x")
        self.assert_nothing(phone)
        self.tell_mac("unreadable off")
        self.assertEqual(self.given(phone)[0], "x")

    def test_newer_copy_follows_unanswered_one(self):
        """返事を待つ間にコピーされたものは、返事のあとに最後の1つだけ渡す"""
        phone = self.ready()
        self.mac_copy("1")
        kind, payload = receive(phone)
        for text in "23":
            self.mac_copy(text)
        self.assert_nothing(phone)
        send(phone, RECEIVED, payload[:4] + bytes([TAKEN]))
        self.assertEqual(self.given(phone)[0], "3")
        self.assert_nothing(phone)

    def test_both_directions_at_once(self):
        """大きなコピーが同時にすれ違っても止まらない"""
        phone = self.ready()
        self.assert_nothing(phone)
        self.tell_mac("large 1000000")
        head = exactly(phone, 5)
        send(phone, COPY, struct.pack(">II", 1, 60_000) + b"p" * 1_000_000)
        size, kind = struct.unpack(">IB", head)
        self.assertEqual((kind, len(exactly(phone, size))), (COPY, 1_000_008))
        self.assertEqual(receive(phone), (RECEIVED, struct.pack(">IB", 1, OLD)))


class TestRegistration(CopyCase):
    options = "settle=0", "registration=2", "confirm=1"
    NEW = b"z" * 16

    def link(self, command="register"):
        """QR コードに入るリンクの中身。"""
        times = sum(line.startswith("リンク: ") for line in self.lines)
        self.tell_mac(command)
        self.wait("リンク: ", times + 1)
        text = [line for line in self.lines if line.startswith("リンク: ")][-1].removeprefix("リンク: ")
        if text == "なし":
            return None
        url = urllib.parse.urlsplit(text)
        self.assertEqual((url.scheme, url.netloc), ("missho", "pair"))
        found = dict(urllib.parse.parse_qsl(url.query))
        self.assertEqual((found["v"], found["a"]), (str(VERSION), f"192.168.10.2:{self.address[1]}"))
        return [base64.urlsafe_b64decode(found[name] + "=" * (-len(found[name]) % 4)) for name in "ct"]

    def setUp(self):
        super().setUp()
        self.tell_mac("sethome")
        self.wait("状態: home")

    def try_register(self, secret, number=NEW):
        """合言葉の確認まで。(接続, 種類, 中身)"""
        phone = self.dial()
        kind, answer, expected = self.greet(phone, key=secret, number=number, purpose=REGISTER)
        if kind == PROOF:
            self.assertEqual(answer, expected)
        return phone, kind, answer

    def register(self, secret, number=NEW, name="試しのスマホ"):
        """最後まで登録し、鍵を返す。"""
        phone, kind, _ = self.try_register(secret, number)
        self.assertEqual(kind, PROOF)
        kind, payload = receive(phone)
        self.assertEqual((kind, payload[32:].decode()), (NEW_KEY, "試しのMac"))
        send(phone, PHONE_NAME, name.encode())
        self.assertEqual(receive(phone), (REGISTERED, b""))
        self.assert_closed(phone)
        return payload[:32]

    def assert_closed_registration(self, number=NEW):
        phone = self.dial()
        send(phone, HELLO, make_hello(number=number, purpose=REGISTER))
        self.assertEqual(receive(phone), refusal(CLOSED))

    def saved(self):
        return json.loads(pathlib.Path(self.folder.name, "phones.json").read_text())

    def test_register_then_copy_both_ways(self):
        fingerprint, secret = self.link()
        self.assertEqual(fingerprint, hashlib.sha256(self.dial().getpeercert(True)).digest())
        self.assertEqual(len(secret), 16)
        key = self.register(secret)
        self.wait("登録した: 試しのスマホ")
        self.wait("一覧: スマホ1,スマホ2,スマホa,スマホb,試しのスマホ")
        phone = self.ready(key=key, number=self.NEW)
        self.assertEqual(self.copy(phone, "スマホから")[1], TAKEN)
        self.mac_copy("Macから")
        self.assertEqual(self.given(phone)[0], "Macから")
        self.assertEqual(pathlib.Path(self.folder.name, "phones.json").stat().st_mode & 0o777, 0o600)
        everything = "\n".join(self.lines)  # 記録に鍵を残さない（リンクは試験用の表示だけ）
        self.assertNotIn(base64.b64encode(key).decode(), everything)

    def test_ticket_works_only_once(self):
        _, secret = self.link()
        self.register(secret)
        self.assert_closed_registration(b"y" * 16)
        self.assertEqual(len(self.saved()), 5)

    def test_expired_and_closed(self):
        self.assert_closed_registration()  # 受け付けを始めていない
        self.link()
        self.tell_mac("unregister")
        self.tell_mac("sync")
        self.wait("済んだ")
        self.assert_closed_registration()
        self.link()
        self.wait("登録の時間切れ")
        self.assert_closed_registration()

    def test_wrong_and_replaced_ticket_refused(self):
        _, old = self.link()
        _, new = self.link()
        for secret in (b"x" * 16, old):
            _, kind, answer = self.try_register(secret)
            self.assertEqual((kind, answer), refusal(WRONG_PROOF))
        self.register(new)

    def test_old_ticket_does_not_use_up_new_one(self):
        """前の合言葉で確認を始めたあとに、QR コードを作り直した"""
        _, old = self.link()
        phone = self.dial()
        hello = make_hello(number=self.NEW, purpose=REGISTER)
        send(phone, HELLO, hello)
        theirs = receive(phone)[1]
        _, new = self.link()
        send(phone, PROOF, make_proof(old, b"phone", hashlib.sha256(phone.getpeercert(True)).digest(), hello, theirs))
        self.assertEqual(receive(phone), refusal(CLOSED))
        self.register(new)

    def test_interrupted_registration_is_not_added(self):
        _, secret = self.link()
        phone, kind, _ = self.try_register(secret)
        self.assertEqual(kind, PROOF)
        self.assert_closed_registration(b"y" * 16)  # 1台が登録している間は、ほかを受け付けない
        phone.close()
        time.sleep(0.1)
        self.assertEqual(len(self.saved()), 4)
        self.register(secret)  # 同じ QR コードで、もう一度できる

    def test_silent_registration_is_cut(self):
        _, secret = self.link()
        phone, _, _ = self.try_register(secret)
        self.assertEqual(receive(phone)[0], NEW_KEY)
        self.assert_closed(phone)
        self.assertEqual(len(self.saved()), 4)

    def test_same_phone_again_replaces_key(self):
        number = b"1" * 16
        old = self.ready()
        key = self.register(self.link()[1], number, "新しい\n名前")
        self.assert_closed(old)
        self.assertEqual(self.greet(self.dial())[:2], refusal(WRONG_PROOF))
        self.ping(self.connected(key=key))
        self.assertEqual([phone["name"] for phone in self.saved()], ["新しい名前", "スマホ2", "スマホa", "スマホb"])

    def test_link_key_and_ticket_are_not_mixed(self):
        _, secret = self.link()
        self.assertEqual(self.greet(self.dial(), key=secret)[:2], refusal(WRONG_PROOF))
        self.assertEqual(self.try_register(KEYS[b"1" * 16], b"1" * 16)[1:], refusal(WRONG_PROOF))

    def test_remove(self):
        a, b = self.ready(number=b"a" * 16), self.ready(number=b"b" * 16)
        waiting = self.dial()  # 確認の途中のもの
        send(waiting, HELLO, make_hello(number=b"a" * 16))
        theirs = receive(waiting)[1]
        self.tell_mac("remove " + (b"a" * 16).hex())
        self.wait("外す: できた")
        self.assert_closed(a)
        send(waiting, PROOF, make_proof(KEYS[b"a" * 16], b"phone", hashlib.sha256(waiting.getpeercert(True)).digest(),
                                        make_hello(number=b"a" * 16), theirs))
        self.assertEqual(receive(waiting), refusal(NOT_REGISTERED))
        self.ping(b)
        self.assertEqual(len(self.saved()), 3)

    def test_no_link_outside_trusted_network(self):
        self.tell_mac("network away")
        self.wait("状態: away")
        self.assertIsNone(self.link())
        self.assert_closed_registration()

    def test_cannot_save(self):
        _, secret = self.link()
        os.chmod(self.folder.name, 0o500)
        self.addCleanup(os.chmod, self.folder.name, 0o700)
        phone, _, _ = self.try_register(secret)
        receive(phone)
        send(phone, PHONE_NAME, b"x")
        self.assertEqual(receive(phone), refusal(CANNOT_SAVE))

    def test_phones_survive_restart_and_broken_file(self):
        key = self.register(self.link()[1])
        self.finish(self.mac)
        self.launch()
        self.ping(self.connected(key=key, number=self.NEW))
        self.finish(self.mac)
        file = pathlib.Path(self.folder.name, "phones.json")
        file.write_text("こわれた")
        self.launch()
        phone = self.dial()
        send(phone, HELLO, make_hello())
        self.assertEqual(receive(phone), refusal(NOT_REGISTERED))
        self.assertEqual(pathlib.Path(self.folder.name, "phones.json.broken").read_text(), "こわれた")  # 消さずに残す
        self.addCleanup(self.finish, self.mac)


class TestNoAnswer(CopyCase):
    options = "settle=0", "answer=0.4"

    def test_unanswered_copy_is_given_again_but_not_forever(self):
        phone = self.ready()
        self.assert_nothing(phone)
        self.mac_copy("x")
        for _ in range(3):
            self.assertEqual(self.given(phone, None)[0], "x")
            self.assert_closed(phone)
            phone = self.ready()
        self.assert_nothing(phone)
        self.mac_copy("y")  # 次のコピーは渡す
        self.assertEqual(self.given(phone)[0], "y")
        time.sleep(0.5)  # 返事をしたあとは、期限が来ても切らない
        self.ping(phone)

    def test_menu_send_without_answer(self):
        phone = self.ready()
        self.tell_mac("send")
        self.given(phone, None)
        self.wait("送る: noAnswer")


class TestMenuSend(CopyCase):
    def test_sends_anything_and_reports(self):
        """動き始める前のコピーでも、自動送信がオフでも、渡し済みでも届く"""
        self.tell_mac("autosend off")
        phone = self.ready()
        self.assert_nothing(phone)
        for times in (1, 2):
            self.tell_mac("send")
            self.assertEqual(self.given(phone)[0], "before")
            self.wait("送る: できた", times)
        self.wait("送信しました(6文字・スマホ・手動)", 2)
        self.tell_mac("send")
        self.given(phone, OLD)
        self.wait("送る: phoneIsNewer")

    def test_refusals(self):
        phone = self.ready()
        self.assert_nothing(phone)
        self.tell_mac("secret on")
        self.tell_mac("send")
        self.wait("送る: concealed")
        self.tell_mac("secret off")
        self.mac_copy(" ")
        self.tell_mac("send")
        self.wait("送る: empty")
        self.assert_nothing(phone)

    def test_waits_for_unlock(self):
        self.tell_mac("send")
        self.wait("送る: noPhone")
        self.assertEqual(self.given(self.ready())[0], "before")


class TestSleep(CopyCase):
    options = "settle=0", "sleep=0.3"

    def sleep(self):
        before = len(self.lines)
        self.tell_mac("sleep")
        self.wait("眠れる: ")
        return int(next(line for line in self.lines[before:] if "眠れる" in line).split()[1].removesuffix("ミリ秒"))

    def assert_refused(self):
        with self.assertRaises((ssl.SSLError, ConnectionError)):
            self.dial()

    def test_sleep_cuts_and_wake_accepts(self):
        self.tell_mac("display off")
        self.tell_mac("sethome")
        self.wait("名前: en7")
        phone, stuck = self.ready(), self.raw()
        self.assert_nothing(phone)
        phone.settimeout(1)
        self.assertLess(self.sleep(), 900)  # 時間切れではなく、切れ終わったのを見て戻る
        self.assert_closed(phone)
        self.assertEqual(stuck.recv(1), b"")
        self.wait("名前: なし")
        for _ in range(3):  # 画面が消えている間は、時間がたっても断る
            time.sleep(0.2)
            self.assert_refused()
        self.mac_copy("眠っている間")
        self.tell_mac("wake")
        self.wait("名前: en7", 2)
        self.assertEqual(self.given(self.ready())[0], "眠っている間")

    def test_accepts_after_display_is_on_without_wake(self):
        self.sleep()
        self.assert_refused()
        time.sleep(0.4)
        self.ping(self.connected())

    def test_sleep_without_phones_is_quick(self):
        self.assertLess(self.sleep(), 100)

    def test_network_loss_while_asleep_is_not_logged(self):
        self.tell_mac("display off")
        self.tell_mac("sethome")
        self.wait("信頼するネットワークに接続中です")
        self.sleep()
        self.tell_mac("network none")
        time.sleep(0.5)
        self.tell_mac("network home")
        self.tell_mac("wake")
        time.sleep(0.3)
        self.assertEqual(sum("ネットワークに接続中" in line for line in self.lines), 1)


class TestHome(CopyCase):
    def test_status_and_name_follow_the_network(self):
        self.wait("状態: noHome")
        self.assertFalse([line for line in self.lines if line.startswith("名前: ")])
        self.tell_mac("network none")
        self.tell_mac("sethome")
        self.wait("自宅の記録: noRouter")
        self.tell_mac("network home")
        self.tell_mac("sethome")
        self.wait("自宅の記録: できた")
        self.wait("状態: home")
        self.wait("名前: en7")
        self.tell_mac("network away")
        self.wait("状態: away")
        self.wait("名前: なし")
        self.wait("信頼するネットワークの外です(受け付けません)")

    def test_number_of_phones(self):
        phone = self.connected()
        self.wait("スマホ: 1台")
        phone.close()
        self.wait("スマホ: 0台")


class TestDetail(CopyCase):
    def details(self):
        file = pathlib.Path(self.folder.name, "detail")
        return [json.loads(line) for line in file.read_text().splitlines()] if file.exists() else []

    def test_follows_both_directions(self):
        pathlib.Path(self.folder.name, "detail-on").touch()
        phone = self.ready()
        self.mac_copy("Macのコピー")
        self.given(phone)
        self.assertEqual(self.copy(phone, "スマホのコピー", number=9)[1], TAKEN)
        self.assert_nothing(phone)
        self.tell_mac("secret on")
        self.mac_copy("隠すもの")
        self.assert_nothing(phone)
        phone.close()
        self.wait(ENDED)
        self.tell_mac("sleep")
        self.wait("眠れる")
        with self.assertRaises((ssl.SSLError, ConnectionError)):
            self.dial()
        found = {line["ev"]: line for line in self.details()}
        sent, answered, got = found["mac_to_phone"], found["phone_answered"], found["phone_to_mac"]
        self.assertEqual((sent["head"], sent["manual"], sent["ver"]), ("Macのコピー", False, answered["ver"]))
        self.assertEqual(answered["result"], "taken")
        self.assertEqual((got["head"], got["n"], got["result"]), ("スマホのコピー", 9, "taken"))
        self.assertEqual(found["disconnected"]["why"], "相手が切った")
        self.assertIn("このスマホから届いたもの", [line.get("why") for line in self.details()])
        self.assertLessEqual({"connected", "request", "mac_copied", "sleep", "refused_asleep", "log"}, found.keys())
        self.assertNotIn("隠すもの", str(self.details()))
        self.assertNotIn("のコピー", pathlib.Path(self.folder.name, "log").read_text())  # 普段の記録には出ない


if __name__ == "__main__":
    unittest.main()
