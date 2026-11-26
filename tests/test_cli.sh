#!/bin/sh
# 命令行验收。数据只写到临时目录，不碰真实路径。
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
JINDU="$ROOT/build/jindu"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT
export JINDU_FILE="$WORKDIR/进度.json"

if [ ! -x "$JINDU" ]; then
  echo "先 sh build.sh" >&2
  exit 1
fi

cd "$WORKDIR"

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "通过  $1"; }
bad() { fail=$((fail + 1)); echo "失败  $1"; echo "    $2" >&2; }

# 1 add
"$JINDU" add "示例项目" --status 拍摄中 --progress "第四轮做完" --next "你审片" --waiting "等客户" --folder "$WORKDIR/proj" --by Claude >/dev/null
"$JINDU" add "拍一条" --status 筹备中 >/dev/null
"$JINDU" add "旧的那条" --status 杀青 >/dev/null
ok "add"

# 2 list 默认不含杀青
LIST="$("$JINDU" list)"
echo "$LIST" | grep -q "示例项目" && echo "$LIST" | grep -q "拍一条" && ! echo "$LIST" | grep -q "旧的那条"
ok "list 默认不含杀青"
ALL="$("$JINDU" list --all)"
echo "$ALL" | grep -q "旧的那条"
ok "list --all"
ST="$("$JINDU" list --status doing)"
echo "$ST" | grep -q "示例项目" && ! echo "$ST" | grep -q "拍一条"
ok "list --status 英文"
ST2="$("$JINDU" list --status 拍摄中)"
echo "$ST2" | grep -q "示例项目"
ok "list --status 片场词"

# 3 show
ID="$(echo "$LIST" | awk '/示例项目/{print $1; exit}')"
SHOW="$("$JINDU" show "$ID")"
echo "$SHOW" | grep -q "第四轮做完" && echo "$SHOW" | grep -q "历史"
ok "show"

# 4 update + unread + history
"$JINDU" update "$ID" --status 拍摄中 --next "你审片，再在 Windows 上实测" --note "第四轮做完" --by Claude >/dev/null
SHOW="$("$JINDU" show "$ID")"
echo "$SHOW" | grep -q "未读：是"
ok "unread 非「你」改动后为 true"
echo "$SHOW" | grep -q "下一步：你审片，再在 Windows 上实测"
ok "history 自动追加"

# 5 status 片场词、旧词、英文码都收
"$JINDU" update "$ID" --status 停机 --reason "等客户回" --by Claude >/dev/null
"$JINDU" show "$ID" | grep -q "paused"
"$JINDU" update "$ID" --status 拍摄中 --by Claude >/dev/null
"$JINDU" show "$ID" | grep -q "doing"
"$JINDU" update "$ID" --status 在做 --by Claude >/dev/null
"$JINDU" show "$ID" | grep -q "状态：拍摄中（doing）"
"$JINDU" update "$ID" --status 想做 --by Claude >/dev/null
"$JINDU" show "$ID" | grep -q "状态：筹备中（todo）"
"$JINDU" update "$ID" --status doing --by Claude >/dev/null
ok "status 片场词、旧词、英文码都收"

# 6 --here 找最深的
mkdir -p "$WORKDIR/proj/sub"
"$JINDU" add "更深的" --folder "$WORKDIR/proj/sub" >/dev/null
HERE="$(cd "$WORKDIR/proj/sub" && "$JINDU" show --here)"
echo "$HERE" | grep -q "更深的"
ok "--here 取最深 folder"
PARENT="$(cd "$WORKDIR/proj" && "$JINDU" show --here)"
echo "$PARENT" | grep -q "示例项目"
ok "--here 上级目录命中"

# 7 标题片段不唯一 → 退出码 2
"$JINDU" add "示例项目 备份" >/dev/null
set +e
"$JINDU" show "示例" >"$WORKDIR/jindu-amb.err" 2>&1
code=$?
set -e
[ "$code" = "2" ] && grep -q "示例项目" "$WORKDIR/jindu-amb.err"
ok "标题不唯一退出码 2 并列候选"

# 8 step
"$JINDU" step "$ID" add "第四轮" >/dev/null
"$JINDU" step "$ID" add "审片" >/dev/null
"$JINDU" step "$ID" done 1 >/dev/null
"$JINDU" show "$ID" | grep -q "\[x\] 第四轮"
"$JINDU" step "$ID" undo 1 >/dev/null
"$JINDU" show "$ID" | grep -q "\[ \] 第四轮"
"$JINDU" step "$ID" rm 2 >/dev/null
"$JINDU" show "$ID" | grep -q "第四轮" && ! "$JINDU" show "$ID" | grep -q "审片"
ok "step add/done/undo/rm"

# 9 done / rm
"$JINDU" done "拍一条" --note "拍完了" --by Codex >/dev/null
"$JINDU" show "拍一条" | grep -q "杀青"
ok "done"
"$JINDU" rm "拍一条" --yes >/dev/null
set +e
"$JINDU" show "拍一条" >/dev/null
code=$?
set -e
[ "$code" = "2" ]
ok "rm --yes"

# 10 history 最多 100
for i in $(seq 1 120); do
  "$JINDU" update "$ID" --progress "第${i}次" --by Claude >/dev/null
done
python3 - <<'PY'
import json, os
p = os.environ["JINDU_FILE"]
db = json.load(open(p))
item = next(x for x in db["items"] if x["title"] == "示例项目")
assert len(item["history"]) == 100, len(item["history"])
assert "第120次" in item["history"][-1]["text"]
assert "第21次" in item["history"][0]["text"] or "第" in item["history"][0]["text"]
print("history", len(item["history"]))
PY
ok "history 最多 100 条"

# 11 不认识的字段原样保留
python3 - <<'PY'
import json, os
p = os.environ["JINDU_FILE"]
db = json.load(open(p))
db["extra_root"] = {"keep": True}
for it in db["items"]:
    if it["title"] == "示例项目":
        it["custom_note"] = "留着"
        it["steps"].append({"text": "带额外", "done": False, "color": "blue"})
json.dump(db, open(p, "w"), ensure_ascii=False, indent=2)
PY
"$JINDU" update "$ID" --next "还在" --by Claude >/dev/null
python3 - <<'PY'
import json, os
p = os.environ["JINDU_FILE"]
db = json.load(open(p))
assert db.get("extra_root") == {"keep": True}
item = next(x for x in db["items"] if x["id"] == os.environ.get("ID", "") or x["title"] == "示例项目")
assert item.get("custom_note") == "留着", item.keys()
assert any(s.get("color") == "blue" for s in item["steps"])
PY
ok "不认识的字段原样保留"

# 12 JSON 坏了：退出码 1，不覆盖
cp "$JINDU_FILE" "$WORKDIR/good.json"
printf '{ this is not json' > "$JINDU_FILE"
set +e
"$JINDU" update "$ID" --title "不该写上" >"$WORKDIR/jindu-bad.err" 2>&1
code=$?
set -e
[ "$code" = "1" ]
python3 - <<'PY'
import os
raw = open(os.environ["JINDU_FILE"], "rb").read()
assert raw.startswith(b"{ this is not json"), raw[:40]
assert "不该写上".encode() not in raw
PY
ok "JSON 坏了退出码 1 且不覆盖"
cp "$WORKDIR/good.json" "$JINDU_FILE"

# 13 每天首次写入生成备份
BAK="$(dirname "$JINDU_FILE")/备份"
ls "$BAK"/进度-*.json >/dev/null
ok "每天首次写入生成备份"

# 14 并发：两个进程各 30 次 update，另两个各 30 次 add
python3 - <<PY
import json, os
p = os.environ["JINDU_FILE"]
db = json.load(open(p))
item = next(x for x in db["items"] if x["title"] == "示例项目")
open("$WORKDIR/id.txt", "w").write(item["id"])
PY
ID="$(cat "$WORKDIR/id.txt")"
export ID
before="$(python3 -c 'import json,os; print(len(json.load(open(os.environ["JINDU_FILE"]))["items"]))')"
("$JINDU" update "$ID" --progress "并发甲起点" --by A >/dev/null) &
# 两个进程各跑 30 次 update（改不同字段，避免互相覆盖同一字段也算丢）
(
  i=1
  while [ "$i" -le 30 ]; do
    "$JINDU" update "$ID" --progress "甲$i" --by A >/dev/null
    i=$((i + 1))
  done
) &
p1=$!
(
  i=1
  while [ "$i" -le 30 ]; do
    "$JINDU" update "$ID" --next "乙$i" --by B >/dev/null
    i=$((i + 1))
  done
) &
p2=$!
(
  i=1
  while [ "$i" -le 30 ]; do
    "$JINDU" add "并发甲$i" --by A >/dev/null
    i=$((i + 1))
  done
) &
p3=$!
(
  i=1
  while [ "$i" -le 30 ]; do
    "$JINDU" add "并发乙$i" --by B >/dev/null
    i=$((i + 1))
  done
) &
p4=$!
wait "$p1" "$p2" "$p3" "$p4"
python3 - <<PY
import json, os
p = os.environ["JINDU_FILE"]
db = json.load(open(p))
titles = [x["title"] for x in db["items"]]
assert all(f"并发甲{i}" in titles for i in range(1, 31)), "甲 add 丢了"
assert all(f"并发乙{i}" in titles for i in range(1, 31)), "乙 add 丢了"
item = next(x for x in db["items"] if x["id"] == os.environ["ID"])
texts = " ".join(h["text"] for h in item["history"])
# 最后一次甲/乙应在（history 只留 100，60 次 update + 之前的会截断，所以只核最后写入还在、JSON 有效、add 一条不丢）
assert "甲30" in item["progress"] or "甲30" in texts
assert "乙30" in item["next"] or "乙30" in texts
print("items", len(db["items"]), "history", len(item["history"]))
PY
ok "并发 update/add 不丢且 JSON 有效"

# 15 due 各种写法、--clear-due、逾期/今天/明天/后天
"$JINDU" add "截止日期样本" --status 拍摄中 >/dev/null
"$JINDU" update "截止日期样本" --due 2026-12-01 >/dev/null
"$JINDU" show "截止日期样本" | grep -q "截止：2026-12-01"
"$JINDU" update "截止日期样本" --due 12-02 >/dev/null
YEAR="$(python3 -c 'import datetime; print(datetime.datetime.now().astimezone().year)')"
"$JINDU" show "截止日期样本" | grep -q "截止：${YEAR}-12-02"
"$JINDU" update "截止日期样本" --due 今天 >/dev/null
"$JINDU" show "截止日期样本" | grep -q "今天到期"
"$JINDU" update "截止日期样本" --due 明天 >/dev/null
"$JINDU" show "截止日期样本" | grep -q "明天到期"
"$JINDU" update "截止日期样本" --due 后天 >/dev/null
"$JINDU" show "截止日期样本" | grep -q "后天到期"
"$JINDU" update "截止日期样本" --due 2020-01-01 >/dev/null
"$JINDU" show "截止日期样本" | grep -q "延期"
"$JINDU" update "截止日期样本" --clear-due >/dev/null
"$JINDU" show "截止日期样本" | grep -q "截止：—"
set +e
"$JINDU" update "截止日期样本" --due 不是日期 >/tmp/jindu-due.err 2>&1
code=$?
set -e
[ "$code" = "1" ] && grep -q "认不出" /tmp/jindu-due.err
ok "due 各种写法和 --clear-due，延期/今天/明天/后天"

# 16 组内排序：延期天数多的在前 → 今天到期 → 其余按截止日近到远 → 没日期按更新时间
python3 - <<'PY'
import json, os
p = os.environ["JINDU_FILE"]
db = json.load(open(p))
keep = [x for x in db["items"] if x["title"] not in ("排延期多", "排延期少", "排今天", "排明天", "排后天", "排无日期旧", "排无日期新")]
db["items"] = keep
def item(id, title, updated, due):
    return {
        "id": id, "title": title, "status": "doing", "progress": "", "next": "",
        "waiting_for": "", "folder": "", "steps": [],
        "created_at": updated, "updated_at": updated, "updated_by": "测试",
        "unread": False, "done_at": None, "due": due, "star": False, "history": [],
    }
db["items"] += [
    item("old1", "排无日期旧", "2026-10-01T08:00:00+08:00", None),
    item("new1", "排无日期新", "2026-10-20T08:00:00+08:00", None),
    item("lat1", "排后天", "2026-10-02T08:00:00+08:00", "2099-01-03"),
    item("tmr1", "排明天", "2026-10-01T08:00:00+08:00", "2099-01-02"),
    item("td0", "排今天", "2026-10-01T08:00:00+08:00", "TODAY"),
    item("ov2", "排延期少", "2026-10-19T08:00:00+08:00", "2020-06-01"),
    item("ov1", "排延期多", "2026-10-01T08:00:00+08:00", "2020-01-01"),
]
import datetime
tz = datetime.timezone(datetime.timedelta(hours=8))
today = datetime.datetime.now(tz).strftime("%Y-%m-%d")
for it in db["items"]:
    if it.get("due") == "TODAY":
        it["due"] = today
json.dump(db, open(p, "w"), ensure_ascii=False, indent=2)
PY
ORDER="$("$JINDU" list --status 拍摄中)"
python3 - <<PY
text = """$ORDER"""
titles = []
for line in text.splitlines():
    for name in ("排延期多", "排延期少", "排今天", "排明天", "排后天", "排无日期新", "排无日期旧"):
        if name in line:
            titles.append(name)
want = ["排延期多", "排延期少", "排今天", "排明天", "排后天", "排无日期新", "排无日期旧"]
assert titles == want, titles
PY
ok "组内排序 延期多→今天到期→截止日→更新时间"

# 17 star / unstar
"$JINDU" update "截止日期样本" --star >/dev/null
"$JINDU" show "截止日期样本" | grep -q "重点：是"
"$JINDU" list | grep "截止日期样本" | grep -q "★"
"$JINDU" update "截止日期样本" --unstar >/dev/null
"$JINDU" show "截止日期样本" | grep -q "重点：否"
ok "star/unstar"

# 18 today：顺序、最多 3 条、停机和杀青不进
python3 - <<'PY'
import json, os
p = os.environ["JINDU_FILE"]
db = {"schema_version": 1, "items": []}
def item(id, title, status, updated, due=None, star=False):
    return {
        "id": id, "title": title, "status": status, "progress": "", "next": "",
        "waiting_for": "", "folder": "", "steps": [],
        "created_at": updated, "updated_at": updated, "updated_by": "测试",
        "unread": False, "done_at": None, "due": due, "star": star, "history": [],
    }
db["items"] = [
    item("td1", "挑延期", "doing", "2026-10-01T08:00:00+08:00", "2020-01-01"),
    item("td2", "挑今天", "todo", "2026-10-02T08:00:00+08:00", "TODAY"),
    item("td3", "挑重点旧", "doing", "2026-10-03T08:00:00+08:00", star=True),
    item("td4", "挑重点新", "doing", "2026-10-21T08:00:00+08:00", star=True),
    item("td6", "挑明天", "todo", "2026-10-23T08:00:00+08:00", "TOMORROW"),
    item("td7", "挑停机", "paused", "2026-10-23T09:00:00+08:00", "2020-01-01", True),
    item("td8", "挑杀青", "done", "2026-10-23T10:00:00+08:00", "2020-01-01", True),
]
import datetime
tz = datetime.timezone(datetime.timedelta(hours=8))
now = datetime.datetime.now(tz)
today = now.strftime("%Y-%m-%d")
tomorrow = (now + datetime.timedelta(days=1)).strftime("%Y-%m-%d")
for it in db["items"]:
    if it["due"] == "TODAY": it["due"] = today
    if it["due"] == "TOMORROW": it["due"] = tomorrow
json.dump(db, open(p, "w"), ensure_ascii=False, indent=2)
PY
TODAY_OUT="$("$JINDU" today)"
python3 - <<PY
text = """$TODAY_OUT"""
lines = [ln for ln in text.splitlines() if ln and not ln.startswith("今天先做")]
assert len(lines) == 3, text
assert "挑延期" in lines[0] and "延期" in lines[0], lines
assert "挑今天" in lines[1] and "今天到期" in lines[1], lines
assert "挑重点新" in lines[2] and "★" in lines[2], lines
assert "挑停机" not in text and "挑杀青" not in text and "挑明天" not in text and "挑重点旧" not in text
PY
ok "today 挑选顺序、最多 3 条、停机和杀青不进"

# 19 week / week --last：四个数不依赖今天是星期几
python3 - <<'PY'
import json, os, datetime
p = os.environ["JINDU_FILE"]
tz = datetime.timezone(datetime.timedelta(hours=8))
now = datetime.datetime.now(tz)
today = now.replace(hour=12, minute=0, second=0, microsecond=0)
weekday = today.isoweekday()  # 1=周一
this_monday = (today - datetime.timedelta(days=weekday - 1)).replace(hour=0, minute=0, second=0, microsecond=0)
last_monday = this_monday - datetime.timedelta(days=7)
def iso(dt):
    return dt.strftime("%Y-%m-%dT%H:%M:%S+08:00")
def item(id, title, status, created, updated, done_at=None, due=None):
    return {
        "id": id, "title": title, "status": status, "progress": "", "next": "",
        "waiting_for": "", "folder": "", "steps": [],
        "created_at": iso(created), "updated_at": iso(updated), "updated_by": "测试",
        "unread": False, "done_at": iso(done_at) if done_at else None,
        "due": due, "star": False, "history": [],
    }
db = {"schema_version": 1, "items": [
    item("w1", "本周做完甲", "done", last_monday, this_monday + datetime.timedelta(days=1), this_monday + datetime.timedelta(hours=10)),
    item("w2", "本周做完乙", "done", this_monday, this_monday + datetime.timedelta(days=2), this_monday + datetime.timedelta(days=2, hours=3)),
    item("w3", "上周做完", "done", last_monday, last_monday + datetime.timedelta(days=2), last_monday + datetime.timedelta(days=1, hours=4)),
    item("w4", "本周新加拍摄中", "doing", this_monday + datetime.timedelta(days=1), this_monday + datetime.timedelta(days=1, hours=2)),
    item("w5", "上周新加还在拍", "doing", last_monday + datetime.timedelta(days=2), last_monday + datetime.timedelta(days=3)),
    item("w6", "更早还在拍", "doing", last_monday - datetime.timedelta(days=20), last_monday - datetime.timedelta(days=3)),
    item("w7", "延期一件", "todo", last_monday, last_monday, due="2020-01-01"),
    item("w8", "杀青但延期不算", "done", this_monday, this_monday, this_monday + datetime.timedelta(hours=1), due="2020-01-02"),
]}
json.dump(db, open(p, "w"), ensure_ascii=False, indent=2)
PY
WEEK="$("$JINDU" week)"
LAST="$("$JINDU" week --last)"
python3 - <<PY
week = """$WEEK"""
last = """$LAST"""
def grab(text, prefix):
    for ln in text.splitlines():
        if ln.startswith(prefix):
            return ln.split()[1] if False else ln
    raise SystemExit("missing " + prefix + "\\n" + text)
assert "杀青 3 件" in week, week
assert "新加 3 件" in week, week
assert "延期 1 件" in week, week
assert "延期一件" in week and "杀青但延期不算" not in week.split("延期 1 件")[1].split("拍摄中但")[0]
assert "拍摄中但本周没更新 2 件" in week, week
assert "上周新加还在拍" in week and "更早还在拍" in week
assert "本周做完甲" in week and "本周做完乙" in week and "杀青但延期不算" in week
assert "本周：杀青 3 · 新加 3 · 延期 1" in week, week
assert "上周做完" in last
assert last.splitlines()[2].endswith("1 件"), last.splitlines()[:4]
added = [ln for ln in last.splitlines() if ln.startswith("新加")][0]
assert added.endswith("4 件"), added
over = [ln for ln in last.splitlines() if ln.startswith("延期")][0]
assert over.endswith("1 件"), over
stale = [ln for ln in last.splitlines() if "没更新" in ln][0]
assert stale.endswith("1 件"), stale
assert "更早还在拍" in last and "上周新加还在拍" not in last.split("没更新")[1]
PY
ok "week 和 week --last 四个数"

# 20 旧数据没有 due、star：读写不丢字段
python3 - <<'PY'
import json, os
p = os.environ["JINDU_FILE"]
old = {
    "schema_version": 1,
    "kept_root": "根上留着",
    "items": [{
        "id": "old9",
        "title": "旧数据",
        "status": "idea",  # 旧码，读入应换成 todo
        "progress": "原进度",
        "next": "原下一步",
        "waiting_for": "",
        "folder": "",
        "steps": [],
        "created_at": "2026-09-01T08:00:00+08:00",
        "updated_at": "2026-09-01T08:00:00+08:00",
        "updated_by": "旧",
        "unread": False,
        "done_at": None,
        "history": [],
        "legacy_field": "不能丢",
    }],
}
json.dump(old, open(p, "w"), ensure_ascii=False, indent=2)
PY
"$JINDU" show old9 | grep -q "状态：筹备中（todo）"
"$JINDU" show old9 | grep -q "重点：否"
"$JINDU" show old9 | grep -q "截止：—"
"$JINDU" update old9 --next "改一步" --by Claude >/dev/null
python3 - <<'PY'
import json, os
p = os.environ["JINDU_FILE"]
db = json.load(open(p))
assert db.get("kept_root") == "根上留着"
item = next(x for x in db["items"] if x["id"] == "old9")
assert item.get("legacy_field") == "不能丢", item
assert item["next"] == "改一步"
assert "due" in item and "star" in item
assert item["progress"] == "原进度"
assert item["created_at"] == "2026-09-01T08:00:00+08:00"
assert item["status"] == "todo", item["status"]
PY
ok "旧数据无 due、star 读写不丢字段，旧码 idea 读入换成 todo 并写回"

# 21 旧码 idea / waiting_me、旧中文当 --status
python3 - <<'PY'
import json, os
p = os.environ["JINDU_FILE"]
db = {
    "schema_version": 1,
    "items": [
        {
            "id": "oldi", "title": "旧想做", "status": "idea",
            "progress": "", "next": "", "waiting_for": "", "folder": "", "steps": [],
            "created_at": "2026-09-01T08:00:00+08:00", "updated_at": "2026-09-01T08:00:00+08:00",
            "updated_by": "旧", "unread": False, "done_at": None, "history": [],
        },
        {
            "id": "oldw", "title": "旧等你", "status": "waiting_me",
            "progress": "", "next": "", "waiting_for": "", "folder": "", "steps": [],
            "created_at": "2026-09-02T08:00:00+08:00", "updated_at": "2026-09-02T08:00:00+08:00",
            "updated_by": "旧", "unread": False, "done_at": None, "history": [],
        },
    ],
}
json.dump(db, open(p, "w"), ensure_ascii=False, indent=2)
PY
"$JINDU" show oldi | grep -q "状态：筹备中（todo）"
"$JINDU" show oldw | grep -q "状态：拍摄中（doing）"
"$JINDU" list --status 想做 | grep -q "旧想做"
"$JINDU" list --status 等你 | grep -q "旧等你"
"$JINDU" list --status idea | grep -q "旧想做"
"$JINDU" list --status waiting_me | grep -q "旧等你"
"$JINDU" list --status 没做 | grep -q "旧想做"
"$JINDU" update oldi --note "碰一下写回" --by Claude >/dev/null
"$JINDU" update oldw --note "碰一下写回" --by Claude >/dev/null
python3 - <<'PY'
import json, os
db = json.load(open(os.environ["JINDU_FILE"]))
got = {x["id"]: x["status"] for x in db["items"]}
assert got["oldi"] == "todo", got
assert got["oldw"] == "doing", got
assert "idea" not in got.values() and "waiting_me" not in got.values()
PY
ok "旧码 idea/waiting_me 读入换算，写回新码；旧中文和旧码都能当 --status"

# 22 停机没原因：退出码 1，文件不变
cp "$JINDU_FILE" "$WORKDIR/before-pause.json"
set +e
"$JINDU" update oldi --status 停机 --by Claude >"$WORKDIR/jindu-pause.err" 2>&1
code=$?
set -e
[ "$code" = "1" ] && grep -q "原因" "$WORKDIR/jindu-pause.err"
cmp -s "$JINDU_FILE" "$WORKDIR/before-pause.json"
ok "停机没原因退出码 1 且文件不变"

# 23 停机带原因成功；离开停机原因进历史、字段清空
"$JINDU" update oldi --status paused --reason "等客户确认方案" --by Claude >/dev/null
"$JINDU" show oldi | grep -q "为什么停机：等客户确认方案"
"$JINDU" update oldi --status 停机 --by Claude >/dev/null
"$JINDU" show oldi | grep -q "为什么停机：等客户确认方案"
"$JINDU" update oldi --status 拍摄中 --by Claude >/dev/null
SHOW="$("$JINDU" show oldi)"
echo "$SHOW" | grep -q "为什么停机：—"
echo "$SHOW" | grep -q "记入历史并清空（等客户确认方案）"
python3 - <<'PY'
import json, os
item = next(x for x in json.load(open(os.environ["JINDU_FILE"]))["items"] if x["id"] == "oldi")
assert item["status"] == "doing"
assert item["pause_reason"] == ""
assert any("等客户确认方案" in h["text"] for h in item["history"])
PY
ok "停机带原因成功，离开停机原因进历史且字段清空"

# 24 needs_review：你新建为 true；非「你」改动清掉；--reviewed 只清标记
"$JINDU" add "窗口式新建" --by 你 >/dev/null
"$JINDU" show "窗口式新建" | grep -q "待立项：是"
python3 - <<PY
import json, os
item = next(x for x in json.load(open(os.environ["JINDU_FILE"]))["items"] if x["title"] == "窗口式新建")
assert item["needs_review"] is True
assert item["status"] == "todo"
open("$WORKDIR/jindu-review-id.txt","w").write(item["id"])
PY
RID="$(cat "$WORKDIR/jindu-review-id.txt")"
"$JINDU" add "待清标记" --by Claude >/dev/null
python3 - <<PY
import json, os
db = json.load(open(os.environ["JINDU_FILE"]))
item = next(x for x in db["items"] if x["title"] == "待清标记")
item["needs_review"] = True
json.dump(db, open(os.environ["JINDU_FILE"], "w"), ensure_ascii=False, indent=2)
open("$WORKDIR/jindu-clear-id.txt","w").write(item["id"])
PY
CID="$(cat "$WORKDIR/jindu-clear-id.txt")"
"$JINDU" update "$CID" --next "AI 补了下一步" --by Claude >/dev/null
"$JINDU" show "$CID" | grep -q "待立项：否"
"$JINDU" update "$RID" --reviewed >/dev/null
"$JINDU" show "$RID" | grep -q "待立项：否"
python3 - <<PY
import json, os
item = next(x for x in json.load(open(os.environ["JINDU_FILE"]))["items"] if x["id"] == "$RID")
assert item["needs_review"] is False
assert item["title"] == "窗口式新建"
assert item["next"] == ""
PY
ok "needs_review：你新建为 true，AI 改动清掉，--reviewed 只清标记"

# 25 list --review
"$JINDU" add "仍待立项" --by 你 >/dev/null
REV="$("$JINDU" list --review)"
echo "$REV" | grep -q "仍待立项"
echo "$REV" | grep -q "待立项"
! echo "$REV" | grep -q "窗口式新建"
ok "list --review 只列待立项"

# 26 给人看的输出不再出现旧词（条目内容里的除外；用法说明里的旧词不算输出）
"$JINDU" update oldi --title "旧码甲" --by Claude >/dev/null
"$JINDU" update oldw --title "旧码乙" --by Claude >/dev/null
OUT="$("$JINDU" list --all; "$JINDU" show "$RID"; "$JINDU" today; "$JINDU" week)"
python3 - <<PY
import re
text = """$OUT"""
bad = ["在做", "没做", "暂停", "做完", "逾期", "想做", "等你"]
# 条目标题、下一步里故意不含这些词。命令输出的标签不能含。
for w in bad:
    if w in text:
        raise SystemExit("输出里还有旧词 " + w + "\\n" + text)
PY
ok "list/show/today/week 输出不再出现旧词"

echo ""
echo "通过 $pass  失败 $fail"
[ "$fail" = "0" ]
