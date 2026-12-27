"""DS_Store に写った、作った人の Finder の「タブバーを表示」をオフにする。Finder への指示では変えられないので、値の1バイトを書き換える"""
import plistlib
import struct
import sys

path = sys.argv[1]
data = bytearray(open(path, "rb").read())
start = data.index(b"bwspblob") + 12  # 窓の設定。長さ（4バイト）のあとに中身が続く
end = start + struct.unpack(">I", data[start - 4:start])[0]
window = plistlib.loads(bytes(data[start:end]))
if window["ShowTabView"]:
    wanted = window | {"ShowTabView": False}
    for i in range(start, end):
        if data[i] != 0x09:  # 0x09 が「はい」、0x08 が「いいえ」
            continue
        data[i] = 0x08
        try:
            if plistlib.loads(bytes(data[start:end])) == wanted:
                break
        except Exception:
            pass
        data[i] = 0x09
    else:
        sys.exit("タブバーの設定を書き換えられませんでした")
    open(path, "wb").write(data)
