"""Missho:M のメニューと設定の試験。先に mac/ で ./build.sh trial を実行しておく。

試し用のアプリを標準入力の指示で操作する。本物の設定・クリップボード・ログイン項目には触れず、
窓も出さない（メニューバーのアイコンだけは、動かしている間、画面に出る）。スマホの役は link_test.py と同じ。
"""
import base64
import json
import os
import pathlib
import re
import subprocess
import tempfile
import threading
import time
import unittest
import urllib.parse

import link_test
from link_test import COPY, OLD, RECEIVED, REQUEST, TAKEN, receive, send, struct

MAC = pathlib.Path(__file__).parents[1]
# 番号を変えれば、いくつかに分けて同時に動かせる
PORT = int(os.environ.get("MISSHO_TRIAL_PORT", 8767))
APP = MAC / ".build/trial/MisshoM.app/Contents/MacOS/MisshoM"

JAPANESE = re.compile(r"[ぁ-んァ-ヶ一-龠]")


class TestTexts(unittest.TestCase):
    def test_every_text_exists_and_is_used(self):
        """コードで使う文が言語ファイルに全部あり、使わない文が残っていない"""
        code = "".join(p.read_text() for p in (MAC / "Sources/MisshoApp").glob("*.swift"))
        used = set(re.findall(r'"((?:state|menu|send|settings|network|phones|about|log|button|list|remove|register|remake|welcome)\.[A-Za-z.]+)"', code))
        for file in (MAC / "Resources").glob("*.lproj/Localizable.strings"):
            keys = re.findall(r'^"([^"]+)" = ', file.read_text(), re.M)
            self.assertEqual(len(keys), len(set(keys)))
            self.assertEqual(set(keys), used)

    def test_languages_match(self):
        """日本語と英語で、同じ文に同じ種類の値が入る。英語に日本語が残っていない"""
        def values(text):
            return sorted(re.sub(r"\d\$", "", found) for found in re.findall(r"%(?:\d\$)?0?\d?[d@]", text))
        for name in ("Localizable", "InfoPlist"):
            ja, en = (dict(re.findall(r'^"([^"]+)" = "((?:[^"\\]|\\.)*)";', (MAC / f"Resources/{x}.lproj/{name}.strings").read_text(), re.M))
                      for x in ("ja", "en"))
            self.assertEqual(set(ja), set(en))
            for key, text in en.items():
                self.assertEqual(values(ja[key]), values(text), key)
                self.assertIsNone(JAPANESE.search(text), key)

    def test_log_is_translated(self):
        """記録に書く文に、全部英語がある。詳しい記録だけに出る理由（inner）は、日本語のまま"""
        inner = {"相手が切った", "生存確認が来ない", "登録が済んだ", "スマホの登録を解除", "スマホを登録し直した", "新しい接続に入れ替え",
                 "コピーの返事がない", "Macが眠る", "ネットワークの登録を解除", "渡し済み", "コピーの時刻がわからない", "渡さないと決めたもの",
                 "このスマホから届いたもの", "落ち着くのを待つ", "生存時間切れ", "自動送信がオフ"}
        found = set()
        for file in (*(MAC / "Sources/MisshoCore").glob("*.swift"), MAC / "Sources/MisshoApp/Engine.swift"):
            for line in file.read_text().splitlines():
                line = re.sub(r"(^|\s)//.*", "", line)
                found |= {text for text in re.findall(r'"([^"]*)"', line) if JAPANESE.search(text)}
        words = dict(re.findall(r'^"([^"]+)" = "([^"]*)";', (MAC / "Resources/en.lproj/Log.strings").read_text(), re.M))
        self.assertEqual(found - inner, set(words))
        for text, english in words.items():
            self.assertEqual(re.findall(r"%[d@]", text), re.findall(r"%[d@]", english))
            self.assertIsNone(JAPANESE.search(english))

    def test_no_text_in_code(self):
        """画面に出る文を、コードに直接書いていない（記録と、試し用のものは除く）"""
        for file in (MAC / "Sources/MisshoApp").glob("*.swift"):
            if file.name == "Trial.swift":
                continue
            for line in file.read_text().splitlines():
                line = re.sub(r"(^|\s)//.*", "", line)
                if "journal.log" not in line:
                    self.assertIsNone(re.search(r'"[^"]*[ぁ-んァ-ヶ一-龠][^"]*"', line), f"{file.name}: {line}")


class TestApp(unittest.TestCase):
    phones = True
    language = "ja"  # この Mac の言語の設定に左右されないように
    start = {}  # 起動するときに足す環境変数
    certificate = None  # 始めから置いておく証明書
    networks = {"home": "", "office": "職場"}

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = pathlib.Path(folder.name)
        (self.folder / "networks.json").write_text(json.dumps(
            [{"router": router, "name": name, "added": "2026-01-01T00:00:00Z"} for router, name in self.networks.items()]))
        if self.phones:
            link_test.write_phones(self.folder)
        if self.certificate:
            (self.folder / "certificate.pem").write_text(self.certificate)
        self.app = subprocess.Popen([APP, "-AppleLanguages", f"({self.language})"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True,
                                    env={**os.environ, "MISSHO_TRIAL_FOLDER": str(self.folder), "MISSHO_TRIAL_REGISTRATION": "4",
                                         "MISSHO_TRIAL_PORT": str(PORT), **self.start})
        self.addCleanup(self.finish)
        self.lines = []
        threading.Thread(target=self.collect, daemon=True).start()

    def finish(self):
        self.app.terminate()
        self.app.wait(5)
        self.app.stdin.close()
        self.app.stdout.close()

    def collect(self):
        for line in self.app.stdout:
            self.lines.append(line.rstrip("\n"))

    def tell(self, command):
        self.app.stdin.write(command + "\n")
        self.app.stdin.flush()

    def ask(self, command, end="おわり"):
        """指示を送り、end で始まる行までに出た行を返す。"""
        before, limit = len(self.lines), time.monotonic() + 10
        self.tell(command)
        while not any(line.startswith(end) for line in self.lines[before:]):
            self.assertIsNone(self.app.poll(), "アプリが終わっている")
            self.assertLess(time.monotonic(), limit, (command, self.lines[before:]))
            time.sleep(0.01)
        return self.lines[before:]

    def wait_for(self, command, text):
        """command の答えに text が出るまで、くり返し聞く。"""
        limit = time.monotonic() + 8
        while True:
            found = self.ask(command)
            if any(text in line for line in found):
                return found
            self.assertLess(time.monotonic(), limit, (text, found))
            time.sleep(0.05)

    def phone(self, number=b"1" * 16):
        """相手の確認まで済んだスマホの役。"""
        helper = link_test.LinkCase()
        helper.address = "127.0.0.1", PORT
        phone = helper.connected(number=number)
        self.addCleanup(helper.doCleanups)
        send(phone, REQUEST)
        return phone

    def given(self, phone, result=TAKEN):
        kind, payload = receive(phone)
        self.assertEqual(kind, COPY)
        send(phone, RECEIVED, payload[:4] + bytes([result]))
        return payload[8:].decode()

    def saved(self, name):
        return json.loads((self.folder / f"{name}.json").read_text())

    def register(self, number=b"z" * 16, name="試しのスマホ"):
        """窓の QR コードを読み取り、スマホの役で登録して、鍵を返す。"""
        self.tell("window スマホを登録")
        self.wait_for("settings", "残り ")
        link = self.ask("link", "リンク: ")[-1].removeprefix("リンク: ")
        found = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(link).query))
        self.assertEqual(found["a"], f"192.168.10.2:{PORT}")
        secret = base64.urlsafe_b64decode(found["t"] + "==")
        helper = link_test.LinkCase()
        helper.address = "127.0.0.1", PORT
        self.addCleanup(helper.doCleanups)
        phone = helper.dial()
        self.assertEqual(base64.urlsafe_b64decode(found["c"] + "="), link_test.hashlib.sha256(phone.getpeercert(True)).digest())
        kind, answer, expected = helper.greet(phone, key=secret, number=number, purpose=link_test.REGISTER)
        self.assertEqual((kind, answer), (link_test.PROOF, expected))
        key = receive(phone)[1][:32]
        send(phone, link_test.PHONE_NAME, name.encode())
        self.assertEqual(receive(phone)[0], link_test.REGISTERED)
        return key

    def windows(self):
        return [line for line in self.lines if line.startswith("窓: ")]


class TestMenu(TestApp):
    def test_no_pictures_in_menu(self):
        self.assertNotIn("絵つき", "".join(self.ask("menu")))

    def test_first_look(self):
        menu = self.wait_for("menu", "受信中（スマホを待っています）")
        self.assertEqual(menu[0], "アイコン: menu-on 2")  # 普通の画面用と、細かい画面用
        self.assertEqual([line.removeprefix("項目: ") for line in menu[1:-1]], [
            "－  状態: 受信中（スマホを待っています）", "－  最後の受信: 記録なし", "－  最後の送信: 記録なし",
            "○  スマホへ送る", "○✓ 自動で送る", "○  停止",
            "○  設定…", "○  Missho:Mを終了"])

    def test_copies_show_up(self):
        self.wait_for("menu", "スマホを待っています")
        phone = self.phone()
        self.wait_for("menu", "状態: スマホとつながっています")
        send(phone, COPY, struct.pack(">II", 1, 0) + "スマホから".encode())
        self.assertEqual(receive(phone), (RECEIVED, struct.pack(">IB", 1, TAKEN)))
        self.assertEqual(self.ask("paste", "中身")[-1], "中身: スマホから")
        self.tell("copy Macから来た")
        self.assertEqual(self.given(phone), "Macから来た")
        menu = "\n".join(self.wait_for("menu", "（7文字）"))
        self.assertRegex(menu, r"最後の受信: \d+:\d\d:\d\d（5文字）")
        self.assertRegex(menu, r"最後の送信: \d+:\d\d:\d\d（7文字）")
        self.phone(b"2" * 16)
        self.wait_for("menu", "状態: スマホ2台とつながっています")

    def test_autosend_and_send(self):
        self.wait_for("menu", "スマホを待っています")
        self.tell("click 自動で送る")
        self.wait_for("menu", "○  自動で送る")
        phone = self.phone()
        self.tell("copy 手で送る")
        time.sleep(1.5)
        self.tell("click スマホへ送る")
        self.assertEqual(self.given(phone, OLD), "手で送る")
        self.ask("menu")
        self.assertEqual(self.windows(), ["窓: 送れませんでした / スマホのコピーの方が新しいため、上書きしませんでした / OK"])
        phone.close()
        self.wait_for("menu", "スマホを待っています")
        self.tell("click スマホへ送る")
        self.wait_for("menu", "○  スマホへ送る")
        self.assertEqual(self.windows()[-1], "窓: スマホとつながっていません / 有効時間内につながれば届きます / OK")

    def test_stop_and_start(self):
        self.wait_for("menu", "スマホを待っています")
        phone = self.phone()
        self.wait_for("menu", "つながっています")
        self.tell("click 停止")
        menu = self.wait_for("menu", "状態: 停止中")
        self.assertIn("menu-off", menu[0])
        self.assertIn("項目: －  スマホへ送る", menu)
        with self.assertRaises((OSError, EOFError)):
            receive(phone)
        with self.assertRaises(OSError):
            self.phone()
        self.tell("click 開始")
        self.wait_for("menu", "スマホを待っています")
        self.phone()
        self.wait_for("menu", "つながっています")

    def test_away(self):
        self.wait_for("menu", "スマホを待っています")
        for router, icon, words in (("other", "menu-attention", "未登録のネットワークに接続中"), ("none", "menu-attention", "ネットワークを確認できません"),
                                    ("home", "menu-on", "スマホを待っています")):
            self.tell(f"network {router}")
            self.assertIn(icon, self.wait_for("menu", words)[0])

    def test_clipboard_denied(self):
        """macOS の設定で読み取りを拒否されたら、理由と、設定への近道を出す"""
        self.wait_for("menu", "スマホを待っています")
        self.assertNotIn("システム設定で許可する", "".join(self.ask("menu")))
        self.tell("deny on")
        self.assertIn("menu-attention", self.wait_for("menu", "クリップボードの読み取りが許可されていません")[0])
        self.assertIn("?Privacy_Pasteboard", self.ask("click システム設定で許可する…", "設定を開く: ")[-1])
        self.tell("deny off")
        self.assertIn("menu-on", self.wait_for("menu", "スマホを待っています")[0])

    def test_debugging_is_shown(self):
        (self.folder / "detail-on").touch()
        self.wait_for("menu", "デバッグ中")

    def test_sleep_and_wake(self):
        self.wait_for("menu", "スマホを待っています")
        phone = self.phone()
        self.tell("sleep")
        with self.assertRaises((OSError, EOFError)):
            receive(phone)
        with self.assertRaises(OSError):
            self.phone()
        self.tell("wake")
        self.wait_for("menu", "スマホを待っています")
        self.phone()

    def test_port_in_use_is_shown_and_retried(self):
        self.wait_for("menu", "スマホを待っています")
        self.tell("click 停止")
        self.wait_for("menu", "停止中")
        with link_test.socket.socket() as other:
            # 前の試験の通信のなごりがあっても、番号を取れるようにする
            other.setsockopt(link_test.socket.SOL_SOCKET, link_test.socket.SO_REUSEADDR, 1)
            other.bind(("127.0.0.1", PORT))
            other.listen()
            self.tell("click 開始")
            self.assertIn("menu-attention", self.wait_for("menu", f"ポート{PORT}は他のアプリが使用中")[0])
            self.tell("click 設定…")
            self.wait_for("settings", f"文字: ポート{PORT}は他のアプリが使用中です")
        self.wait_for("menu", "スマホを待っています")

    def test_open_again(self):
        """動いているときにもう一度開くと、設定の窓が出る。読み上げでは、何のボタンかがわかる"""
        self.wait_for("menu", "スマホを待っています")
        self.assertEqual(self.ask("settings"), ["おわり"])
        self.tell("reopen")
        self.wait_for("settings", "登録済み: 4台")
        spoken = self.ask("speech")
        for name in ("登録済みのスマホ、一覧を見る…", "信頼するネットワーク、一覧を見る…"):
            self.assertIn(f"読み上げ: {name}", spoken)
        self.tell("press 一覧を見る… 2")
        self.tell("window 信頼するネットワーク")
        self.assertIn("読み上げ: 職場、登録を解除", self.ask("speech"))

    def test_keys(self):
        """⌘A・⌘C・⌘V は選んだ欄に、⌘W は窓に効く"""
        self.wait_for("menu", "スマホを待っています")
        self.tell("reopen")
        self.wait_for("settings", "登録済み: 4台")
        self.assertEqual(self.ask("key c", "キー: ")[-1], "キー: なし")  # 何も選んでいない
        self.tell("edit 有効時間 5")
        for key in "acvx":
            self.assertIn("Text", self.ask(f"key {key}", "キー: ")[-1], key)
        self.assertIn("Window", self.ask("key w", "キー: ")[-1])

    def test_quit(self):
        self.wait_for("menu", "スマホを待っています")
        self.tell("click Missho:Mを終了")
        self.assertEqual(self.app.wait(5), 0)


class TestSettings(TestApp):
    def setUp(self):
        super().setUp()
        self.wait_for("menu", "スマホを待っています")
        self.tell("click 設定…")

    def test_general(self):
        shown = self.ask("settings")
        for line in ("部品: ○✓ ログイン時に起動", "部品: ○✓ 自動で送る", "文字: 2", "文字: 1000",
                     "文字: 目安：日本語で約33万文字、英数字で約100万文字"):  # ログイン時に起動は、最初からオン
            self.assertIn(line, shown)
        self.assertNotIn("システム設定", "".join(shown))
        self.tell("press ログイン時に起動")
        self.wait_for("settings", "部品: ○  ログイン時に起動")
        self.tell("press 自動で送る")
        self.wait_for("settings", "部品: ○  自動で送る")
        self.wait_for("menu", "○  自動で送る")  # メニューと同じ設定
        self.tell("approval on")
        self.tell("click 設定…")
        self.wait_for("settings", "システム設定を開く")

    def test_small_screen(self):
        """入りきらない画面では、窓を画面の高さに収め、残りはスクロールで見せる"""
        def size():
            return [int(n) for n in re.findall(r"-?\d+", self.ask("size", "高さ")[-1])]
        full, _, hidden = size()
        self.assertEqual(hidden, 0)
        self.tell("screen 500")
        self.tell("click 設定…")
        height, bottom, hidden = size()
        self.assertEqual(height, 500)
        self.assertGreaterEqual(bottom, 60)  # Dock に隠れない
        self.assertAlmostEqual(hidden, full - 500, delta=2)
        self.tell("screen 2000")
        self.tell("click 設定…")
        self.assertEqual((size()[0], size()[2]), (full, 0))

    def test_log(self):
        self.tell("press ログを開く")
        self.tell("window ログ")
        self.wait_for("settings", "待ち受けを始めました")
        self.phone()
        self.wait_for("settings", "スマホがつながりました")  # 開いたまま、新しい行が出る
        self.tell("answer no")
        self.tell("press 書き出す…")
        self.ask("settings")
        self.assertFalse((self.folder / "exported").exists())
        self.tell("answer yes")
        self.tell("press 書き出す…")
        self.ask("settings")
        self.assertRegex("".join(self.lines), r"書き出し: MisshoM-log-\d{4}-\d\d-\d\d\.txt")
        self.assertIn("待ち受けを始めました", (self.folder / "exported").read_text())

    def test_close(self):
        self.tell("press 閉じる")
        self.assertEqual(self.ask("settings"), ["おわり"])  # 見えている窓がない
        self.tell("click 設定…")
        self.wait_for("settings", "ログを開く")

    def test_about(self):
        self.tell("press Missho:Mについて")
        self.tell("window Missho:Mについて")
        shown = "\n".join(self.ask("settings"))
        self.assertRegex(shown, r"文字: バージョン\n文字: \d")
        self.assertIn("文字: 機種", shown)
        self.tell("press すべてコピー")
        copied = self.ask("paste", "macOS: ")
        self.assertEqual(copied[0], "中身: Missho:M")
        self.assertNotIn("192.168", "".join(copied))
        self.tell("press 閉じる")
        self.assertEqual(self.ask("settings"), ["おわり"])

    def test_numbers(self):
        """範囲の外や数でないものは、前の値に戻す。変えた値は、つながっているスマホにすぐ伝わる"""
        phone = self.phone()
        for words in ("1441", "-1", "あ", ""):
            self.tell(f"type 有効時間 {words}")
            self.wait_for("settings", "文字: ⚠️ 0〜1440の数値を入力してください")
            self.assertIn("文字: 2", self.ask("settings"))
        self.tell("type 有効時間 ３０")  # 日本語入力のままの数字
        shown = self.wait_for("settings", "文字: 30")
        self.assertNotIn("数値を入力してください", "".join(shown))
        self.assertEqual(json.loads(receive(phone)[1]), {"lifetime_ms": 1_800_000, "max_bytes": 1_000_000})
        self.tell("type 最大サイズ 100")
        self.wait_for("settings", "目安：日本語で約3.3万文字、英数字で約10万文字")
        self.assertEqual(json.loads(receive(phone)[1])["max_bytes"], 100_000)
        self.tell("type 最大サイズ 1001")
        self.wait_for("settings", "100〜1000の数")

    def test_leaving_a_field(self):
        """欄の外を押したら確かめる。エラーは、窓を閉じるか初期値に戻すと消える"""
        error = "数値を入力してください"
        self.tell("edit 有効時間 9999")
        self.assertNotIn(error, "".join(self.ask("settings")))  # 入力中は何も言わない
        self.tell("tap")
        self.assertIn("文字: 2", self.wait_for("settings", error))
        self.tell("press 閉じる")
        self.tell("click 設定…")
        self.assertNotIn(error, "".join(self.wait_for("settings", "ログイン時に起動")))
        self.tell("edit 有効時間 9999")  # 入力中のまま閉じたとき
        self.tell("press 閉じる")
        self.tell("click 設定…")
        shown = self.wait_for("settings", "ログイン時に起動")
        self.assertNotIn(error, "".join(shown))
        self.assertIn("文字: 2", shown)
        self.tell("edit 有効時間 30")
        self.tell("tap")
        self.wait_for("settings", "文字: 30")
        self.tell(f"type ポート番号 {PORT + 1}")
        self.wait_for("menu", "スマホを待っています")
        self.tell("edit ポート番号 80")
        self.tell(f"press 初期値（{PORT}）に戻す")
        shown = self.wait_for("settings", f"文字: {PORT}")
        self.assertNotIn(error, "".join(shown))

    def test_port(self):
        self.assertIn(f"部品: －  初期値（{PORT}）に戻す", self.ask("settings"))
        phone = self.phone()
        self.tell("type ポート番号 80")
        self.wait_for("settings", "1024〜65535の数")
        link_test.LinkCase().ping(phone)
        self.tell(f"type ポート番号 {PORT + 1}")
        self.wait_for("menu", "スマホを待っています")
        with self.assertRaises(OSError):
            self.phone()
        helper = link_test.LinkCase()
        self.addCleanup(helper.doCleanups)
        helper.address = "127.0.0.1", PORT + 1
        helper.connected()
        self.tell(f"press 初期値（{PORT}）に戻す")
        self.wait_for("settings", f"部品: －  初期値（{PORT}）に戻す")
        self.wait_for("menu", "スマホを待っています")
        self.phone()

    def test_register_and_remove_phone(self):
        shown = self.ask("settings")
        self.assertLess(shown.index("部品: ○  スマホを登録"), shown.index("部品: ○✓ ログイン時に起動"))  # 一番上
        self.assertIn("文字: 登録済み: 4台", shown)
        self.tell("press スマホを登録")
        key = self.register()
        shown = self.wait_for("settings", "文字: 「試しのスマホ」を登録しました")
        self.assertNotIn("残り", "".join(shown))
        self.assertEqual(self.ask("link", "リンク")[-1], "リンク: なし")
        self.tell("press 閉じる")
        helper = link_test.LinkCase()
        self.addCleanup(helper.doCleanups)
        helper.address = "127.0.0.1", PORT
        mine, other = helper.connected(key=key, number=b"z" * 16), self.phone()
        self.tell("window Missho:Mの設定")
        self.wait_for("settings", "文字: 登録済み: 5台")
        self.tell("press 一覧を見る…")
        self.tell("window 登録済みのスマホ")
        self.assertIn("文字: 登録日: 2026/01/01", self.wait_for("settings", "文字: 試しのスマホ"))
        self.tell("answer no")
        self.tell("press 登録を解除 5")
        self.assertIn("文字: 試しのスマホ", self.ask("settings"))
        self.assertIn("「試しのスマホ」の登録を解除しますか？", self.windows()[-1])
        self.tell("answer yes")
        self.tell("press 登録を解除 5")
        with self.assertRaises((OSError, EOFError)):  # その1台だけ切れる
            receive(mine)
        link_test.LinkCase().ping(other)
        self.assertNotIn("試しのスマホ", "".join(self.ask("settings")))
        self.assertEqual(len(self.saved("phones")), 4)

    def test_register_expires_and_again(self):
        self.tell("press スマホを登録")
        self.tell("window スマホを登録")
        self.wait_for("settings", "残り 0:0")
        first = self.ask("link", "リンク")[-1]
        self.wait_for("settings", "文字: このQRコードは使えなくなりました")
        self.tell("press 新しいQRコードを表示")
        self.wait_for("settings", "残り 0:0")
        self.assertNotEqual(self.ask("link", "リンク")[-1], first)
        self.register()

    def test_closing_or_leaving_stops_registration(self):
        def closed():
            helper = link_test.LinkCase()
            self.addCleanup(helper.doCleanups)
            helper.address = "127.0.0.1", PORT
            phone = helper.dial()
            send(phone, link_test.HELLO, link_test.make_hello(purpose=link_test.REGISTER))
            return receive(phone) == link_test.refusal(link_test.CLOSED)
        self.tell("press スマホを登録")
        self.tell("window スマホを登録")
        self.wait_for("settings", "残り ")
        self.assertFalse(closed())
        self.tell("press 閉じる")
        self.ask("settings")
        self.assertTrue(closed())
        self.tell("window Missho:Mの設定")
        self.tell("press スマホを登録")
        self.tell("window スマホを登録")
        self.wait_for("settings", "残り ")
        self.tell("network new")
        self.assertIn("部品: －  新しいQRコードを表示", self.wait_for("settings", "未登録のネットワークに接続中です"))
        self.tell("click 停止")
        self.assertIn("部品: －  新しいQRコードを表示", self.wait_for("settings", "停止中"))
        self.tell("click 開始")
        self.tell("network home")
        self.wait_for("settings", "部品: ○  新しいQRコードを表示")
        self.tell("press 新しいQRコードを表示")
        self.wait_for("settings", "残り ")

    def test_trust_another_place(self):
        """スマホは登録済みで、新しい場所に来た。追加だけして、QR コードは出さない"""
        self.assertIn("文字: 信頼するネットワークに接続中です", self.ask("settings"))
        button = "現在のネットワークを追加"
        self.assertNotIn(button, "".join(self.ask("settings")))  # 登録済みの場所では出さない
        self.tell("network new")
        shown = self.wait_for("settings", f"部品: ○  {button}")
        self.assertIn("部品: －  スマホを登録", shown)
        self.assertIn("文字: 未登録のネットワークに接続中です", shown)
        self.tell("answer no")
        self.tell(f"press {button}")
        self.ask("settings")
        self.assertIn("外出先（カフェなど）では追加しないで", self.windows()[-1])
        self.assertIn("現在のネットワーク（Wi-Fi・192.168.10.1）", self.windows()[-1])
        self.assertEqual(len(self.saved("networks")), 2)
        self.tell("answer yes")
        self.tell("name 実家")
        self.tell(f"press {button}")
        self.wait_for("settings", "部品: ○  スマホを登録")
        self.assertIn("信頼するネットワークに追加しました", self.windows()[-1])
        self.assertEqual([(n["router"], n["name"]) for n in self.saved("networks")], [("home", ""), ("office", "職場"), ("new", "実家")])
        self.tell("window スマホを登録")
        self.assertEqual(self.ask("settings"), ["おわり"])
        self.tell("window Missho:Mの設定")
        self.tell("network none")
        shown = self.wait_for("settings", "文字: ネットワークを確認できません")
        self.assertIn("部品: －  スマホを登録", shown)

    def test_remove_network(self):
        phone = self.phone()
        self.tell("press 一覧を見る… 2")
        self.tell("window 信頼するネットワーク")
        shown = self.ask("settings")
        self.assertEqual([line for line in shown if line.startswith("文字")],
                         ["文字: ネットワーク1", "文字: 接続中", "文字: 職場", "文字: 登録日: 2026/01/01"])
        self.tell("answer no")
        self.tell("press 登録を解除")
        self.ask("settings")
        self.assertEqual(len(self.saved("networks")), 2)
        self.tell("answer yes")
        self.tell("press 登録を解除")
        with self.assertRaises((OSError, EOFError)):  # つながっていたスマホも切る
            receive(phone)
        self.assertIn("menu-attention", self.wait_for("menu", "未登録のネットワークに接続中")[0])
        self.assertEqual([n["name"] for n in self.saved("networks")], ["職場"])
        self.tell("press 登録を解除")
        self.wait_for("settings", "⚠️ 登録されていません")
        self.assertIn("menu-attention", self.wait_for("menu", "「信頼するネットワーク」が登録されていません")[0])

    def test_stopped(self):
        self.tell("click 停止")
        shown = self.wait_for("settings", "受信していません")
        self.assertIn("部品: －  スマホを登録", shown)
        self.assertIn("文字: 受信を停止中です", shown)
        self.tell("press 一覧を見る… 2")
        self.tell("window 信頼するネットワーク")
        self.assertIn("部品: －  登録を解除", self.ask("settings"))


class TestUnregistered(TestApp):
    phones = False

    networks = {}

    def test_first_time(self):
        """初めて使うとき：1つのボタンで、ネットワークを信頼して、続けて QR コードを出す"""
        self.wait_for("menu", "「信頼するネットワーク」が登録されていません")
        self.tell("click 設定…")
        button = "ネットワークを信頼してスマホを登録"
        shown = self.wait_for("settings", f"部品: ○  {button}")
        self.assertEqual(shown[:-1], [f"部品: ○  {button}", "部品: ○  通常の設定を開く"])  # ほかには何も出さない
        self.tell("name 自宅")
        self.tell(f"press {button}")
        self.register()
        self.wait_for("menu", "スマホを待っています")
        self.assertEqual([n["name"] for n in self.saved("networks")], ["自宅"])
        self.tell("window Missho:Mの設定")
        self.assertEqual(self.ask("settings"), ["おわり"])  # 登録したので、ボタンだけの窓は閉じている
        self.tell("click 設定…")
        self.wait_for("settings", "登録済み: 1台")

    def test_all_settings(self):
        """ボタンだけの窓から、ふだんの設定へ行ける"""
        self.wait_for("menu", "「信頼するネットワーク」が登録されていません")
        self.tell("click 設定…")
        self.tell("press 通常の設定を開く")
        shown = self.wait_for("settings", "ログイン時に起動")
        self.assertIn("文字: ⚠️ スマホが登録されていません", shown)
        self.assertNotIn("通常の設定を開く", "".join(shown))
        self.tell("click 設定…")  # 開いている間は、そのまま
        self.wait_for("settings", "ログイン時に起動")
        self.tell("press 閉じる")
        self.tell("click 設定…")
        self.wait_for("settings", "通常の設定を開く")

    def test_cannot_register(self):
        """つながっていないときと止めているときは、押せない理由を出す"""
        self.wait_for("menu", "「信頼するネットワーク」が登録されていません")
        self.tell("click 設定…")
        self.tell("network none")
        shown = self.wait_for("settings", "ネットワークを確認できません")
        self.assertIn("部品: －  スマホを登録", shown)
        self.tell("click 停止")
        self.wait_for("settings", "受信を停止中です")

    def test_network_only(self):
        """ネットワークだけ登録して、QR の窓を閉じたとき"""
        self.wait_for("menu", "「信頼するネットワーク」が登録されていません")
        self.tell("click 設定…")
        self.tell("name")
        self.wait_for("settings", "を信頼してスマホを登録")
        self.tell("press ネットワークを信頼してスマホを登録")
        self.assertIn("menu-attention", self.wait_for("menu", "状態: スマホが登録されていません")[0])
        self.tell("click 設定…")
        self.wait_for("settings", "部品: ○  スマホを登録")


class TestPatterns(TestApp):
    """スマホの登録・ネットワークの登録・今いる場所・受信中かどうかの、全部の組み合わせ"""
    places = {"home": {"home": "自宅", "office": "職場"}, "away": {"office": "職場"}, "none": {}}
    phones, networks = False, places["none"]

    def check(self):
        # 起動した直後は状態がわからないので、そろうのを待つ
        here = next(name for name, networks in self.places.items() if networks == self.networks)
        self.wait_for("menu", {"away": "未登録のネットワークに接続中", "none": "「信頼するネットワーク」が登録されていません"}.get(here)
                      or ("スマホを待っています" if self.phones else "スマホが登録されていません"))
        self.tell("click 設定…")
        isStart = not self.phones and here == "none"
        reason = {"none": "「信頼するネットワーク」が登録されていません", "away": "未登録のネットワークに接続中です", "home": None}[here]
        offline = "ネットワークを確認できません"
        stopped = "受信を停止中です"
        for act, reason in (("network home", None if isStart else reason), ("network none", offline), ("click 停止", stopped)):
            self.tell(act)
            if act != "network home":
                self.wait_for("settings", reason)
            shown = self.ask("settings")
            combined = isStart and act == "network home"
            name = "ネットワークを信頼してスマホを登録" if combined else "スマホを登録"
            with self.subTest(act):
                self.assertIn(f"部品: {'－' if reason else '○'}  {name}", shown)
                self.assertEqual([r for r in (offline, stopped, "「信頼するネットワーク」が登録されていません", "未登録のネットワークに接続中です")
                                  if f"文字: {r}" in shown], [reason] if reason else [])
                self.assertEqual("部品: ○  現在のネットワークを追加" in shown, act == "network home" and here != "home" and not isStart)
                self.assertEqual("部品: ○  通常の設定を開く" in shown, isStart)


def pattern(phones, here):
    """組み合わせごとに、始めるときの登録を変えて動かす"""
    def test(self):
        self.check()
    return type(f"TestPattern_{here}_{'phone' if phones else 'nophone'}", (TestPatterns,), {"phones": phones, "networks": TestPatterns.places[here], "test_all": test})


for phones in (True, False):
    for here in TestPatterns.places:
        made = pattern(phones, here)
        globals()[made.__name__] = made
del made, TestPatterns


class TestProtection(TestApp):
    """重要な編集の前の本人確認"""
    def confirmed(self):
        return [line.removeprefix("本人確認: ") for line in self.lines if line.startswith("本人確認: ")]

    def setUp(self):
        super().setUp()
        self.wait_for("menu", "スマホを待っています")
        self.tell("click 設定…")
        self.assertIn("部品: ○✓ 重要な編集を保護", self.wait_for("settings", "重要な編集を保護"))  # 初めはオン

    def test_refused(self):
        """本人でなければ、何も変わらない"""
        self.tell("owner no")
        self.tell("press スマホを登録")
        self.tell("window スマホを登録")
        self.assertNotIn("残り", "".join(self.ask("settings")))  # QR コードの窓は出ない
        self.tell("window Missho:Mの設定")
        self.tell(f"type ポート番号 {PORT + 1}")
        self.assertIn(f"文字: {PORT}", self.ask("settings"))
        self.tell("press 重要な編集を保護")
        self.assertIn("部品: ○✓ 重要な編集を保護", self.ask("settings"))
        for button, title, name in (("一覧を見る…", "登録済みのスマホ", "phones"), ("一覧を見る… 2", "信頼するネットワーク", "networks")):
            before = self.saved(name)
            self.tell("window Missho:Mの設定")
            self.tell(f"press {button}")
            self.tell(f"window {title}")
            self.wait_for("settings", "登録を解除")
            self.tell("press 登録を解除")
            self.ask("settings")
            self.assertEqual(self.saved(name), before)
        self.tell("window Missho:Mの設定")
        self.tell("network new")
        self.wait_for("settings", "部品: ○  現在のネットワークを追加")
        self.tell("press 現在のネットワークを追加")
        self.ask("settings")
        self.assertEqual(len(self.saved("networks")), 2)
        self.assertEqual(self.confirmed(), ["スマホの登録", "ポート番号の変更", "「重要な編集を保護」のオフ", "スマホの登録の解除",
                                            "信頼するネットワークの解除", "信頼するネットワークの追加"])

    def test_not_asked(self):
        """ふだんの設定では聞かない。やめたときも聞かない"""
        self.tell("type 有効時間 30")
        self.tell("type 最大サイズ 500")
        self.tell("press 自動で送る")
        self.tell("type ポート番号 80")
        self.tell(f"type ポート番号 {PORT}")
        self.tell("answer no")
        self.tell("press 一覧を見る…")
        self.tell("window 登録済みのスマホ")
        self.tell("press 登録を解除")
        self.ask("settings")
        self.assertEqual(self.confirmed(), [])

    def test_off_and_on(self):
        """オフの間は聞かない。オンに戻すときも聞かない"""
        self.tell("press 重要な編集を保護")
        self.assertIn("部品: ○  重要な編集を保護", self.ask("settings"))
        self.assertEqual(self.saved("protection"), {"isOn": False})
        self.tell("owner no")
        self.tell("press スマホを登録")
        self.register()
        self.tell("window Missho:Mの設定")
        self.tell("press 重要な編集を保護")
        self.assertIn("部品: ○✓ 重要な編集を保護", self.ask("settings"))
        self.assertEqual(self.confirmed(), ["「重要な編集を保護」のオフ"])

    def test_new_code_is_asked_again(self):
        """QR の窓を開いたまま離れても、出し直しには本人確認が要る"""
        self.tell("press スマホを登録")
        self.tell("window スマホを登録")
        self.wait_for("settings", "使えなくなりました")
        self.tell("owner no")
        self.tell("press 新しいQRコードを表示")
        self.assertIn("文字: このQRコードは使えなくなりました", self.ask("settings"))
        self.assertEqual(self.confirmed(), ["スマホの登録"] * 2)

    def test_full(self):
        for index in range(6):  # 初めから4台ある
            self.tell("window Missho:Mの設定")
            self.tell("press スマホを登録")
            self.register(bytes([65 + index]) * 16)
            self.tell("press 閉じる")
        self.tell("window Missho:Mの設定")
        self.wait_for("settings", "登録済み: 10台")
        self.tell("press スマホを登録")
        self.ask("settings")
        self.assertEqual(self.windows()[-1], "窓: これ以上登録できません / 使っていないスマホの登録を解除してください。 / OK")


class TestSealed(TestApp):
    """普段と同じく、登録のデータを暗号にして動かす"""
    start = {"MISSHO_TRIAL_SEALED": "yes"}

    def test_carried_over(self):
        self.wait_for("menu", "スマホを待っています")  # 前の版の登録を引き継いだ
        names = {p.name for p in self.folder.iterdir()}
        self.assertLessEqual({"key", "phones.sealed", "networks.sealed", "certificate.sealed"}, names)
        self.assertFalse({"phones.json", "networks.json", "certificate.pem"} & names)
        self.phone()  # 前の鍵でつながる
        self.wait_for("menu", "スマホとつながっています")
        self.assertNotIn("職場".encode(), (self.folder / "networks.sealed").read_bytes())


class TestBroken(TestApp):
    """証明書のファイルが壊れているとき。確認のうえで作り直すと、同じスマホを登録し直せる"""
    certificate = "壊れた"
    aside = "certificate.pem.broken"

    def test_remake(self):
        self.assertIn("menu-attention", self.wait_for("menu", "証明書のファイルが壊れています")[0])
        self.tell("click 設定…")
        self.assertIn("部品: －  スマホを登録", self.wait_for("settings", "文字: 証明書のファイルが壊れています"))
        self.assertEqual((self.folder / "log").read_text().count("壊れている"), 1)  # くり返し試さない
        for act in ("answer no", "owner no"):  # やめたとき、本人でないとき
            self.tell(act)
            self.tell("click 証明書を作り直す…")
            self.wait_for("menu", "証明書のファイルが壊れています")
            self.assertFalse((self.folder / self.aside).exists())
            self.tell("answer yes")
        self.assertIn("本人確認: 証明書の作り直し", self.lines)
        self.tell("owner yes")
        self.tell("click 証明書を作り直す…")
        self.assertNotIn("証明書を作り直す", "".join(self.wait_for("menu", "スマホを待っています")))
        self.assertTrue((self.folder / self.aside).exists())
        self.wait_for("settings", "登録済み: 4台")  # スマホの登録は残る
        self.tell("press スマホを登録")
        key = self.register(number=b"1" * 16)
        self.assertEqual(len(key), 32)
        self.tell("window Missho:Mの設定")
        self.wait_for("settings", "登録済み: 4台")  # 同じスマホなので、増えない


class TestBrokenSealed(TestBroken):
    start = {"MISSHO_TRIAL_SEALED": "yes"}
    aside = "certificate.sealed.broken"


class TestWelcome(TestApp):
    """初めて動かしたときの案内"""
    phones = False
    networks = {}
    start = {"MISSHO_TRIAL_WELCOME": "yes"}
    ASK = ("窓: スマホを登録しますか？ / 現在のネットワーク（Wi-Fi・192.168.10.1）を信頼するネットワークに追加して、スマホを登録します。 "
           "外出先（カフェなど）では「あとで」を選んでください。  設定からも登録できます。 / 登録する / 名前（自宅など・省略可）")

    def test_yes(self):
        """1つの窓で、ネットワークを信頼して、続けて QR コードを出す。登録まで済む"""
        self.register()
        self.wait_for("menu", "スマホを待っています")
        self.assertEqual(self.windows(), [self.ASK])
        self.assertEqual(len(self.saved("networks")), 1)


class TestWelcomeLater(TestWelcome):
    start = {"MISSHO_TRIAL_WELCOME": "no"}

    def test_yes(self):
        """「あとで」なら何も変えず、もう聞かない"""
        self.wait_for("menu", "「信頼するネットワーク」が登録されていません")
        self.tell("click 停止")
        self.wait_for("menu", "停止中")
        self.tell("click 開始")
        self.wait_for("menu", "「信頼するネットワーク」が登録されていません")
        time.sleep(1.5)
        self.ask("menu")
        self.assertEqual(self.windows(), [self.ASK])
        self.assertEqual(self.saved("networks"), [])


class TestWelcomeOffline(TestWelcome):
    start = {"MISSHO_TRIAL_WELCOME": "yes", "MISSHO_TRIAL_NETWORK": "none"}

    def test_yes(self):
        """つながっていなければ、つながってから聞く"""
        time.sleep(2)
        self.ask("menu")
        self.assertEqual(self.windows(), [])
        self.tell("network home")
        self.register()
        self.assertEqual(self.windows(), [self.ASK])


class TestWelcomeTrusted(TestWelcome):
    networks = {"home": "自宅"}

    def test_yes(self):
        """ネットワークが登録済みなら、スマホのことだけを聞く"""
        self.register()
        self.assertEqual(self.windows(), ["窓: スマホを登録しますか？ / スマホとコピーを共有できるようになります。  設定からも登録できます。 / 登録する"])


class TestWelcomeRegistered(TestWelcome):
    phones = True
    networks = {"home": "自宅"}

    def test_yes(self):
        """登録済みなら聞かない。あとで全部外しても聞かない"""
        self.wait_for("menu", "スマホを待っています")
        self.tell("window 登録済みのスマホ")
        self.tell("click 設定…")
        self.tell("window Missho:Mの設定")
        self.tell("press 一覧を見る…")
        self.tell("window 登録済みのスマホ")
        for _ in json.loads((self.folder / "phones.json").read_text()):
            self.wait_for("settings", "登録を解除")
            count = len(self.saved("phones"))
            self.tell("press 登録を解除")
            limit = time.monotonic() + 5
            while len(self.saved("phones")) == count and time.monotonic() < limit:
                time.sleep(0.05)
        self.wait_for("menu", "スマホが登録されていません")
        time.sleep(0.5)
        self.ask("menu")
        self.assertNotIn("スマホを登録しますか", "".join(self.windows()))


class TestEnglish(TestApp):
    """英語の Mac。画面にも記録にも、日本語が出ない"""
    language = "en"

    def test_english(self):
        self.tell("window Missho:M Settings")
        self.wait_for("menu", "Status: Ready (waiting for your phone)")
        phone = self.phone()
        send(phone, REQUEST)
        self.wait_for("menu", "Status: Connected to your phone")
        self.tell("click Settings…")
        settings = self.wait_for("settings", "Paired phones: 4")
        self.assertTrue(any("1000K English letters, or 333K Japanese" in line for line in settings), settings)
        for line in self.ask("menu") + settings:
            self.assertIsNone(JAPANESE.search(line.partition(": ")[2] or ""), line)
        log = (self.folder / "log").read_text()
        for text in ("Ready for connections", "Connected to a trusted network", "Phone connected"):
            self.assertIn(text, log)
        self.assertIsNone(JAPANESE.search(log), log)


class TestOtherLanguage(TestEnglish):
    """訳のない言語の Mac は、英語になる"""
    language = "fr"


del TestApp  # 共通の部分だけなので、試験としては数えない

if __name__ == "__main__":
    unittest.main()
