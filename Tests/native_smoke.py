"""Interactive macOS smoke test. Needs permission to generate mouse events and inspect Laundry's UI."""
import json
import subprocess
import tempfile
import time
import urllib.request
from pathlib import Path
from websockets.sync.client import connect

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT/"dist/Laundry.app"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
PAGE = """<!doctype html><meta charset=utf-8><title>Laundry QA</title>
<meta http-equiv=Content-Security-Policy content="default-src 'none'; script-src 'unsafe-inline'; connect-src 'none'">
<main>Laundry · 本机拖放验证</main>
<script>window.results=[];ondragover=e=>e.preventDefault();ondrop=async e=>{
e.preventDefault();const files=[...e.dataTransfer.files];for(const f of files)results.push([f.name,await f.text()]);}</script>"""


def wait(check, timeout=40):
    until = time.monotonic() + timeout
    while time.monotonic() < until:
        result = check()
        if result:
            return result
        time.sleep(.15)
    raise AssertionError("Timed out waiting for " + str(check))


def main():
    locked = subprocess.check_output(["/usr/sbin/ioreg", "-n", "Root", "-d1"])
    if b'"CGSSessionScreenIsLocked"=Yes' in locked:
        raise SystemExit("This test needs an unlocked desktop.")
    with tempfile.TemporaryDirectory(prefix="laundry-test-") as directory:
        d = Path(directory)
        helper = d/"probe"
        subprocess.run(["swiftc", str(ROOT/"Tests/MacDragProbe.swift"), "-o", str(helper)], check=True)
        def probe(*args):
            return subprocess.check_output([str(helper), *map(str,args)], text=True).strip()

        def windows(pid):
            return [list(map(int, s.split())) for s in probe("windows", pid).splitlines()]

        def center(r, fraction=.5):
            return r[0]+r[2]//2, r[1]+round(r[3]*fraction)

        page = d/"drop.html"
        page.write_text(PAGE)
        second = d/"additional.v2.MD"
        second.write_text("Follow up at team@example.test. Keep the blue cover.")
        profile = d/"Chrome"
        launching = subprocess.run(["pgrep", "-xf", str(APP/"Contents/MacOS/Laundry")], capture_output=True).returncode != 0
        first_launch = launching and subprocess.run(
            ["defaults", "read", "local.laundry.mac", "hasSeenBundledModelGuide"],
            capture_output=True, text=True).stdout.strip() != "1"
        if launching:
            subprocess.run(["open", "-g", str(APP)], check=True)
        app = int(wait(lambda: subprocess.run(["pgrep","-xf",str(APP/"Contents/MacOS/Laundry")],
                                              capture_output=True,text=True).stdout.strip()))
        def visible(zh, en):
            tree = probe("ax", app)
            return zh in tree or en in tree
        wait(lambda: "AXMenuBarItem" in probe("ax", app))
        if first_launch:
            wait(lambda: "Decider Flash v1.3" in probe("ax", app))
        elif windows(app):
            raise RuntimeError("Close the open Laundry panel before the desktop smoke test.")
        elif "AXPopover" not in probe("ax", app):
            probe("status", app)
        wait(lambda: "app-language" in probe("ax", app))
        settings = probe("ax", app)
        assert all(key in settings for key in ("demo", "open-wash-panel", "model-guide"))
        if "Decider Flash v1.3" not in settings:
            probe("press", app, "model-guide")
        wait(lambda: "Decider Flash v1.3" in probe("ax", app))
        assert visible("已内置", "Included")
        # Clicking the middle of the row should work just like pressing its chevron.
        probe("click", *probe("point", app, "model-guide").split())
        wait(lambda: visible("已收起", "Collapsed") and "Decider Flash v1.3" not in probe("ax", app))
        probe("press", app, "target-apps")
        wait(lambda: "add-target" in probe("ax", app))
        probe("press", app, "model-guide")
        wait(lambda: "Decider Flash v1.3" in probe("ax", app))
        assert "add-target" in probe("ax", app)
        probe("press", app, "target-apps")
        wait(lambda: "add-target" not in probe("ax", app))
        assert "Decider Flash v1.3" in probe("ax", app)
        assert not subprocess.run(["pgrep", "-P", str(app)], capture_output=True).stdout
        probe("status", app)
        wait(lambda: "AXPopover" not in probe("ax", app))
        with subprocess.Popen([CHROME, "--user-data-dir="+str(profile),"--remote-debugging-port=0","--no-first-run",
                "--window-position=40,110","--window-size=730,550","--disable-sync","--no-default-browser-check","--disable-extensions","--disable-background-networking",
                "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE localhost","--app="+page.as_uri()],
                stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL) as chrome, \
             subprocess.Popen([str(helper),"source", str(ROOT/"Examples/试洗样例.txt"), str(second)]) as source:
            try:
                wait(lambda: (profile/"DevToolsActivePort").exists() and windows(chrome.pid) and windows(source.pid))
                port = (profile/"DevToolsActivePort").read_text().splitlines()[0]
                def results():
                    tabs = json.load(urllib.request.urlopen(f"http://127.0.0.1:{port}/json/list",timeout=2))
                    tab = next(t for t in tabs if t["url"] == page.as_uri())
                    with connect(tab["webSocketDebuggerUrl"]) as ws:
                        ws.send(json.dumps({"id":1,"method":"Runtime.evaluate",
                                            "params":{"expression":"window.results","returnByValue":True}}))
                        return json.loads(ws.recv())["result"]["result"].get("value")

                probe("focus",chrome.pid)
                time.sleep(.4)
                fixture = center(windows(source.pid)[0])
                window = windows(chrome.pid)[0]
                target = center(window)
                for cancel in [True, False]:
                    wait(lambda: probe("owner", *fixture) == str(source.pid))
                    probe("begin",*fixture)
                    time.sleep(.4)
                    assert not windows(app), ("Panel above the source", fixture, probe("owner", *fixture), source.pid, windows(app))
                    probe("move",*target)
                    rect = wait(lambda: windows(app))[0]
                    wait(lambda: visible("拖进文件，洗掉隐私", "Drop files to redact"))
                    assert visible("本机 AI", "On-device AI")
                    assert visible("再生成脱敏副本", "get a redacted copy")
                    assert not subprocess.run(["pgrep","-P",str(app)],capture_output=True).stdout
                    if cancel:
                        probe("cancel")
                        wait(lambda: not windows(app))
                    else:
                        spot = center(rect,.7)
                        probe("move",*spot)
                        wait(lambda: visible("松手，让 AI 查隐私", "Release to start the AI scan"))
                        probe("end",*spot)
                wait(lambda: "wash-selection" in probe("ax",app))
                assert visible("规则匹配", "rule matches")
                compact = windows(app)[0]
                grip = compact[0]+65, compact[1]+36
                moved = grip[0]-85 if grip[0] > 180 else grip[0]+85, grip[1]+40
                probe("begin", *grip)
                probe("move", *moved)
                probe("end", *moved)
                wait(lambda: abs(windows(app)[0][0] - compact[0]) >= 55)
                compact = windows(app)[0]
                probe("click", *probe("point", app, "toggle-process").split())
                expanded = wait(lambda: next((r for r in windows(app) if r[3] > compact[3]), None))
                assert (expanded[0], expanded[2]) == (compact[0], compact[2]), (compact, expanded)
                wait(lambda: visible("已汇总文件命中", "File findings combined"))
                assert "additional.v2.MD" in probe("ax", app)
                previous = subprocess.run(["defaults", "read", "local.laundry.mac", "language"],
                                          capture_output=True, text=True).stdout.strip() or "system"
                probe("status", app)
                try:
                    wait(lambda: "app-language" in probe("ax", app))
                    probe("press", app, "English")
                    wait(lambda: "File findings combined" in probe("ax", app))
                    english = probe("ax", app)
                    for label in ("AXWindow | Laundry |", "AXStaticText |  |  | Laundry |", "AXPopover |  | Laundry Settings", "open-wash-panel"):
                        assert label in english, label
                    probe("press", app, "简体中文")
                    wait(lambda: "已汇总文件命中" in probe("ax", app))
                    chinese = probe("ax", app)
                    for label in ("AXWindow | 文件洗衣机 |", "AXStaticText |  |  | 文件洗衣机 |", "AXPopover |  | 文件洗衣机设置", "open-wash-panel"):
                        assert label in chinese, label
                finally:
                    restore = {"chinese": "简体中文", "english": "English", "system": "跟随系统"}[previous]
                    probe("press", app, restore)
                    probe("status", app)
                probe("click", *probe("point", app, "toggle-process").split())
                wait(lambda: windows(app)[0] == compact)
                # The whole disclosure row and the whole category tile should respond on first click.
                probe("click",*probe("point",app,"toggle-samples").split())
                wait(lambda: "lin.xiaohe@example.test" in probe("ax",app))
                probe("click",*probe("point",app,"toggle-samples").split())
                wait(lambda: "lin.xiaohe@example.test" not in probe("ax",app))
                probe("click",*probe("point",app,"category-email").split())
                wait(lambda: visible("清洗 3 类信息", "Redact selected categories (3)"))
                probe("click",*probe("point",app,"category-email").split())
                wait(lambda: visible("清洗 4 类信息", "Redact selected categories (4)"))
                assert not results(), "Browser received a file before the wash"
                suffix = "(Sanitized)" if "Redact selected categories (4)" in probe("ax", app) else "（脱敏版）"
                probe("click",*probe("point",app,"wash-selection").split())
                wait(lambda: visible("副本已就绪", "Copies are ready"))
                probe("click", *probe("point", app, "toggle-process").split())
                wait(lambda: visible("副本已通过回读校验", "Copy verified from disk"))
                assert f"additional.v2{suffix}.MD" in probe("ax", app)
                probe("press", app, "compare-files")
                wait(lambda: "change-count" in probe("ax", app))
                comparison = probe("ax", app)
                assert "compare-picker" in comparison and "lin.xiaohe@example.test" in comparison
                probe("press", app, "close-comparison")
                wait(lambda: "change-count" not in probe("ax", app))
                panel = windows(app)[0]
                drag_label = "拖出 2 个副本" if "拖出 2 个副本" in probe("ax", app) else "Drag out copies (2)"
                start = tuple(map(int,probe("point",app,drag_label).split()))
                probe("begin",*start)
                # Choose a point in the actual receiver and outside the Laundry panel.
                choices = [(window[0]+round(window[2]*x), window[1]+round(window[3]*y))
                           for y in (.18, .4, .7, .88) for x in (.2, .5, .8)]
                choices = [p for p in choices if not (panel[0] <= p[0] <= panel[0]+panel[2]
                                                   and panel[1] <= p[1] <= panel[1]+panel[3])]
                spot = max(choices,key=lambda t: abs(t[1]-start[1]))
                probe("move",*spot)
                probe("end",*spot)
                def both():
                    files = results()
                    return files if len(files) == 2 else None
                received = dict(wait(both))
                assert set(received) == {f"试洗样例{suffix}.txt", f"additional.v2{suffix}.MD"}
                joined = "".join(received.values())
                for secret in ("林小禾","13800001234","lin.xiaohe","示例路","team@example.test"):
                    assert secret not in joined
                assert "确认样稿颜色" in joined and "blue cover" in joined
                wait(lambda: not windows(app))
                print("PASS: native multi-file drag → Chrome hover → optional drop → review → wash → Chrome reads both copies")
            finally:
                probe("cancel")
                for process in (source, chrome):
                    process.terminate()
                    try: process.wait(5)
                    except subprocess.TimeoutExpired: process.kill()

if __name__ == "__main__": main()
