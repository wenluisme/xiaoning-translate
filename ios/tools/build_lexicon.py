"""Builds the keyboard's offline pinyin dictionary from jieba's word frequencies + pypinyin readings.

  python3 tools/build_lexicon.py   ->  Keyboard/Resources/py.txt, t9.txt

py.txt : <pinyin letters>\t<word word ...>          (words most frequent first)
t9.txt : <keypad digits>\t<word|pinyin word|pinyin ...>
Both sorted by key so the keyboard can binary-search them.
"""
import os, re, collections
import jieba
from pypinyin import lazy_pinyin, pinyin, Style

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(HERE, "Keyboard", "Resources")
os.makedirs(OUT, exist_ok=True)
T9 = {c: d for d, cs in {"2": "abc", "3": "def", "4": "ghi", "5": "jkl", "6": "mno", "7": "pqrs", "8": "tuv", "9": "wxyz"}.items() for c in cs}
HAN = re.compile(r"^[一-鿿]{1,6}$")
MAX_WORDS = 160000
PER_KEY = 24

freq = {}
for line in open(os.path.join(os.path.dirname(jieba.__file__), "dict.txt"), encoding="utf-8"):
    w, f, *_ = line.split()
    if HAN.match(w):
        freq[w] = max(freq.get(w, 0), int(f))
# words that should rank high: one per line in tools/boost_words.txt (optional, not committed)
boost = os.path.join(os.path.dirname(os.path.abspath(__file__)), "boost_words.txt")
if os.path.exists(boost):
    for w in open(boost, encoding="utf-8").read().split():
        freq[w] = max(freq.get(w, 0), 300000)
# everyday words for written replies
for w in ("请问 您好 你好 谢谢 感谢 麻烦 稍等 抱歉 不好意思 可以 已经 帮您 处理 查看 确认 收到 好的 没问题 联系 需要 "
          "邮箱 截图 购买 使用 支持 不支持 更换 价格 优惠 试用 测试 网站 地区 国家 城市 是否 还是 一下 "
          "现在 目前 我们 您的 如果 因为 所以 但是 然后 或者 时间 小时 月 账户 注册 登录 密码 用户名 设置 教程").split():
    freq[w] = max(freq.get(w, 0), 300000)

words = sorted(freq.items(), key=lambda kv: -kv[1])[:MAX_WORDS]
py_map = collections.defaultdict(list)
t9_map = collections.defaultdict(list)
seen_char = set()
for w, f in words:
    if len(w) == 1:
        main = lazy_pinyin(w, style=Style.NORMAL)[0]
        readings = {p: (f if p == main else f // 3000) for p in pinyin(w, style=Style.NORMAL, heteronym=True)[0] if p.isalpha()}
        seen_char.add(w)
    else:
        readings = {"".join(lazy_pinyin(w, style=Style.NORMAL)): f}
    for r, f in readings.items():
        r = r.replace("ü", "v")
        if not r.isascii() or not r.isalpha():
            continue
        py_map[r].append((f, w, r))
        t9_map["".join(T9[c] for c in r)].append((f, w, r))

def write(name, m, fmt):
    with open(os.path.join(OUT, name), "w", encoding="utf-8") as fh:
        for k in sorted(m):
            items = sorted(m[k], key=lambda x: -x[0])[:PER_KEY]
            fh.write(k + "\t" + " ".join(fmt(x) for x in items) + "\n")
write("py.txt", py_map, lambda x: x[1])
write("t9.txt", t9_map, lambda x: x[1] + "|" + x[2] + "|" + str(x[0]))
for n in ("py.txt", "t9.txt"):
    p = os.path.join(OUT, n)
    print(n, len(open(p, encoding="utf-8").readlines()), "keys", os.path.getsize(p) // 1024, "KB")

# every syllable that can be typed (for the 9-key syllable column)
syl = sorted({k for k, v in py_map.items() if any(len(w) == 1 for _, w, _ in v)}, key=lambda x: (len(x), x))
with open(os.path.join(OUT, "total.txt"), "w") as fh:
    fh.write(str(sum(f for _, f in words)) + "\n")
with open(os.path.join(OUT, "syllables.txt"), "w") as fh:
    fh.write(" ".join(syl) + "\n")
print("syllables", len(syl))
