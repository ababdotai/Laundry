"""Evaluate covered characters, including partial misses, on a small synthetic regression corpus."""
import os
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT/"Engine"), str(ROOT/"ThirdParty/Decider")]
os.environ["HF_HUB_OFFLINE"] = "1"
from detect import Flash
from documents import Document
from worker import Review

# Each bracket pair labels one sensitive span. Unlabelled controls should remain intact.
CASES = [
    "周四由【钟雨禾】发出会议邀请。", "本次访谈由【南宫夏】和【徐安宁】主持。",
    "请寄到【上海市浦东新区示例路37号2单元601室】，谢谢。", "新地址是【深圳市南山区南山大道18号】。",
    "如果改期，给【+86 138 0000 1234】发短信。", "发到【lin+draft@example.test】即可。",
    "登记的身份证号为【11010519491231002X】。", "银行转账号是【6222021234567890】。",
    "密码：【Sail7!Penguin@42】", "开发环境的 api_key=【sk-EXAMPLE-only1234567890】。",
    "收件人：邹言\n邮箱：【yan.zou@example.test】\n电话：【13912345678】",
    "👩‍💻 请交给【罗伊】核对表格。", "周二的交付内容包括蓝色和绿色两款。",
    "这款水杯的容量为 750 毫升，编号 C-2026-17。", "CHANGELOG\n更新了排版和标点。",
    "Send the brief to 【Avery Morgan】 on Friday.", "Please ask 【Nora Kim】 and 【Sam Bello】 to sign.",
    "Her home address is 【814 Cedar Lane, Portland, OR 97205】.",
    "Call me at 【(415) 555-0163】 after lunch.", "The direct number is 【+44 7700 900123】.",
    "Email 【jules+notes@example.test】 with the green draft.",
    "SSN: 【123-45-6789】", "Use the test card 【4111 1111 1111 1111】.",
    "The access token is 【ghp_abcdefEXAMPLE0123456789】.", "Password: 【Forest7!Seed】",
    "Please ship to 【29 East 18th Street, New York, NY 10003】.",
    "Ask 【Zoë Laurent】 for the English copy.", "The weekly build starts at 09:30 every Thursday.",
    "Keep the table header and footer on the same page.", "Release v1.3.2 ships on 2026-10-17.",
]

def parse(case):
    text, spans = "", []
    rest = case
    while "【" in rest:
        prefix, rest = rest.split("【", 1)
        value, rest = rest.split("】", 1)
        text += prefix
        spans.append((len(text), len(text)+len(value)))
        text += value
    return text + rest, spans

def main():
    model = Flash(ROOT/".local/Model")
    missed, clean_hits = [], []
    total = negatives = unsupported = 0
    start = time.monotonic()
    for case in CASES:
        text, wanted = parse(case)
        review = Review(Document("txt", text.encode()), model, "fixture.txt")
        covered = set()
        for _, a,b,_ in review.hits:
            covered.update(range(a,b))
        for a,b in wanted:
            total += 1
            if not set(range(a,b)).issubset(covered):
                missed.append((text[a:b], "".join(text[i] for i in range(a,b) if i not in covered)))
        if not wanted:
            negatives += 1
            if covered: clean_hits.append(text)
        if review.uncertain:
            unsupported += 1
    print(f"{len(CASES)} files, {total-len(missed)}/{total} fully covered spans, "
          f"{len(clean_hits)}/{negatives} clean files flagged, {unsupported} files with unresolved categories; "
          f"{time.monotonic()-start:.2f}s")
    print("Incomplete spans:", missed)
    print("Flagged controls:", clean_hits)

if __name__ == "__main__": main()
