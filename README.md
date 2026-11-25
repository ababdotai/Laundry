<p align="center">
  <img src="screenshots/wash-cycle.gif" width="88" alt="Laundry’s drum fills, spins and drains during a wash" />
</p>

<h1 align="center">Laundry</h1>

<p align="center">
  <strong>Wash your privacy before send to AI (and anyone).</strong><br/>
  A macOS menu bar app that finds private details in your files and makes a redacted copy to share.
</p>

<p align="center">
  <a href="#build-from-source"><strong>Build Laundry</strong></a> ·
  <a href="Examples/试洗样例.txt">Sample file</a> ·
  <a href="README.zh-CN.md">简体中文</a>
</p>

## 🫧 Give the file a wash before it leaves your Mac

You want an AI assistant to edit a design handoff. It needs the instructions about the blue cover. Does it need the designer’s phone number or email address? Laundry lets you take those out while you’re dragging the file to its destination.

| Original | Copy with phone numbers and emails selected |
| --- | --- |
| Email: design@example.test | Email: `[EMAIL_1]` |
| Phone: (415) 555-0163 | Phone: `[PHONE_2]` |
| Please keep the blue cover. | Please keep the blue cover. |

## 🧺 Your first wash

1. **Drop it in.** Drag one or more files from Finder toward Chrome or the Codex desktop app. Pause over the window and drop the files into Laundry when its panel appears. Dropping directly onto the destination follows its usual upload flow.
2. **Choose what to wash.** Review the matched text, then select categories to redact. Use consistent placeholders or remove the text. **Show details** opens the per-file record of model findings, rule matches and output checks.
3. **Share the copy.** Drag it into the destination or choose **Show in Finder** to inspect it. `Design handoff.txt` becomes `Design handoff-（脱敏版）.txt`. The original stays on your Mac untouched.

<p align="center">
  <img src="screenshots/review-en.png" width="364" alt="Laundry found one phone number and one email in Design handoff.txt. Both categories are selected for redaction." />
</p>

## 🔐 What stays on your Mac

Laundry reads files when you drop them into its panel. The bundled **Perplexity Decider Flash v1.3**, quantized to 4-bit for MLX, screens text and locates matches. Local rules also recognize patterns such as email addresses, phone numbers and credentials. The app loads the model on demand and works offline without an account or API key.

It checks names, addresses, phone numbers, emails, IDs, accounts and credentials. You can remember categories for future washes. New categories and risks the model could not locate prompt a review. Before delivery, Laundry reopens each copy and checks for any selected values still present. A scan can miss private details, so give the copy a final read before sharing.

Copies live in a private cache at `~/Library/Caches/Laundry/Washes/`. Laundry cleans up expired batches after about 24 hours while running or on a subsequent launch. Save a copy elsewhere if you need to keep it.

## 📄 Files you can wash

| Format | What to expect |
| --- | --- |
| TXT, Markdown | Keeps text and line breaks. Reads UTF-8 and UTF-16 with a byte-order mark. |
| CSV | Inspects each cell and rebuilds the table, including quoted fields and embedded newlines. |
| JSON | Checks keys, strings and numbers. Redacting a number turns that value into a string. |
| Text-based PDF | Builds a new PDF from extracted text. Layout, images, signatures, forms and annotations are discarded. Scanned-only pages and encrypted files are unsupported. |

Drop up to **16 files** at once. Each may contain up to **12 MiB** and **160,000 characters**, with **250,000 characters per batch** and **200 pages per PDF**. You can change the target apps in settings. A target applies to the whole app, including ordinary Chrome tabs.

## Build from source

The app targets **Apple silicon Macs running macOS 26 or later**. To build it, install the command-line developer tools with the macOS 27 SDK and `uv`. The following commands were tested on macOS 27.2.

```sh
git clone https://github.com/ababdotai/Laundry.git
cd Laundry
./Scripts/build-app.sh
open dist/Laundry.app
```

Allow about **20 GB of free space** for the first build. It downloads roughly **9.6 GB** of pinned model data, verifies the source files and converts the weights to MLX. The resulting locally signed app includes the model and Python runtime.

On first launch, **On-device AI model** shows **Included**. Click **Try a sample file** to run a real wash with fictional data. You can reopen settings from the menu bar icon. The interface follows the system language and can be switched to English or Simplified Chinese.

<details>
<summary>Run the checks</summary>

```sh
swift test
.venv/bin/python -m unittest discover -s Tests -v
/usr/bin/sandbox-exec -p '(version 1)(allow default)(deny network*)' .venv/bin/python Tests/model_acceptance.py
.venv/bin/python Tests/check_privacy_cases.py
```

The offline acceptance test exercises the packaged model on eight synthetic files across all five formats. It checks that expected private values disappear, designated text survives and original file hashes stay the same. The separate 30-case bilingual regression set was used during development.

The optional desktop test uses a separate Chrome profile and moves the pointer. It requires an unlocked Mac, idle pointer, default manual review settings, and accessibility/input permissions for the test process. See [the desktop test](Tests/native_smoke.py).

</details>

[Third-party sources and licenses](ThirdParty/README.md) · [Issues and feedback](https://github.com/ababdotai/Laundry/issues)
