import Foundation

enum AppLanguage: String, CaseIterable {
    case system, chinese, english

    func usesChinese(preferences: [String] = Locale.preferredLanguages) -> Bool {
        switch self {
        case .chinese: return true
        case .english: return false
        case .system:
            for language in preferences {
                switch Locale(identifier: language).language.languageCode?.identifier {
                case "zh": return true
                case "en": return false
                default: continue
                }
            }
            return false
        }
    }
}

extension Session {
    var appName: String { tr("文件洗衣机", "Laundry") }
    var settingsTitle: String { appName + tr("设置", " Settings") }
    var locale: Locale { Locale(identifier: chinese ? "zh-Hans" : "en") }
    func tr(_ zh: String, _ en: String) -> String { chinese ? zh : en }
    func category(_ key: String) -> String {
        let english = ["person": "Names", "address": "Addresses", "phone": "Phone numbers", "email": "Emails",
                       "identity": "IDs", "account": "Accounts", "credential": "Credentials"]
        return (chinese ? labels[key] : english[key]) ?? key
    }
    func categories(_ keys: [String]) -> String {
        categoryOrder.filter(keys.contains).map(category).joined(separator: tr("、", ", "))
    }
    func errorText(_ raw: String) -> String {
        if chinese { return raw }
        if raw.hasPrefix("本地引擎未完成检查（"), let end = raw.firstIndex(of: "）"),
           let start = raw.firstIndex(of: "（") {
            return "Local inspection failed (\(raw[raw.index(after: start)..<end])). Try again or check the model installation."
        }
        return Self.englishErrors[raw] ?? "The local engine could not complete this job."
    }

    private static let englishErrors = [
        "PDF 处理器无法完成本次操作。": "The PDF processor could not complete this operation.",
        "PDF 无法读取。": "The PDF could not be read.",
        "PDF 损坏、加密或页数超过 200 页。": "The PDF is damaged, encrypted, or longer than 200 pages.",
        "有页面没有可读取的文字。扫描件需要先做 OCR。": "A page has no readable text. Run OCR on the scan first.",
        "PDF 提取文字超过 16 万字符。": "The extracted PDF exceeds 160,000 characters.",
        "文字版 PDF 无法重建或校验。": "The text-only PDF could not be rebuilt or verified.",
        "文本编码无法读取。请先另存为 UTF-8 或带 BOM 的 UTF-16。": "Save the file as UTF-8 or UTF-16 with a byte-order mark and try again.",
        "文件包含二进制控制字符，无法作为文本检查。": "This file contains binary control characters and cannot be checked as text.",
        "单文件上限为 16 万个字符，请分段后检查。": "Split the file into sections of at most 160,000 characters.",
        "JSON 中存在重名字段，无法可靠重建。": "Duplicate JSON keys prevent a reliable rebuild.",
        "JSON 语法无效或嵌套过深。": "The JSON is invalid or nested too deeply.",
        "JSON 包含无法还原为 Unicode 的字符。": "The JSON contains characters that cannot be decoded as Unicode.",
        "CSV 引号或字段格式无效。": "The CSV contains invalid quoting or fields.",
        "不支持这种文件格式。请选择 DOCX、XLSX、PPTX、TXT、Markdown、CSV、JSON 或文字版 PDF。": "Unsupported format. Choose DOCX, XLSX, PPTX, TXT, Markdown, CSV, JSON or a text-based PDF.",
        "Office 文件损坏或结构无法读取。请用 Office 重新另存后再试。": "This Office file is damaged or unreadable. Save a new copy in Office and try again.",
        "Office 文件加密或解压后过大。请先解密或拆分文件。": "This Office file is encrypted or too large when expanded. Unlock or split it first.",
        "Office 文件已加密或使用旧版格式。请另存为未加密的 DOCX、XLSX 或 PPTX。": "The Office file is encrypted or uses an older format. Save an unencrypted DOCX, XLSX or PPTX copy.",
        "Office 内容与扩展名不符，或文件包含宏。请另存为标准 DOCX、XLSX 或 PPTX。": "The Office content doesn’t match the extension or uses macros. Save a standard DOCX, XLSX or PPTX copy.",
        "文件含有暂时无法检查的嵌入对象、外部数据或签名。请在 Office 中移除该对象后再试。": "This file contains an unsupported embedded object, external data source or signature. Remove it in Office and try again.",
        "要脱敏的内容参与公式、工作表名或内部引用。请先在 Office 中修改该值，以保留引用关系。": "The selected text is part of a formula, sheet name or internal reference. Edit it in Office to keep references valid.",
        "公式没有已保存的计算结果。请在 Excel 中重新计算并保存，或粘贴为值。": "A formula has no saved result. Recalculate and save in Excel or paste as values.",
        "Office 文件没有可读取的正文或单元格。图片文字请先做 OCR。": "This Office file has no readable text or cells. Run OCR on image-only content first.",
        "请选择小于 12 MiB 的普通文件。": "Choose a regular file of up to 12 MiB.",
        "文件在读取时发生了变更，请待保存完成后重试。": "The file changed while being read. Wait for it to finish saving and try again.",
        "文件超过 12 MiB。": "The file exceeds 12 MiB.",
        "无法读取文件。请检查读取权限并直接选择原文件。": "Check read permissions and select the original file directly.",
        "清洗设置无效。": "The redaction settings are invalid.",
        "添加脱敏后缀后文件名过长。请缩短原文件名后重试。": "The redacted filename is too long. Shorten the original filename and try again.",
        "重读副本后文字不一致。没有交付任何文件。": "The text changed during verification. No copies were delivered.",
        "复核发现所选内容仍在副本中。请检查原文中的重复项或调整处理方式。": "Selected content remains in the copy. Check repeated values or change the redaction method.",
        "副本的 CSV 列结构发生变化。": "The CSV column structure changed during verification.",
        "每次可检查 1–16 个文件。": "Choose between 1 and 16 files.",
        "一批文件的文字总量超过 25 万字符，请分批检查。": "The batch exceeds 250,000 characters. Check fewer files at once.",
        "本地引擎提前退出，请重试。": "The local engine exited early. Try again.",
        "本地引擎无法启动，请重新打开完整的应用。": "The engine could not start. Open the complete Laundry.app bundle.",
        "请先在设置中启用本机 AI，再重新拖入文件。": "Enable on-device AI in Settings, then drop your files again.",
        "应用内的模型文件不完整，请重新安装完整的应用。": "Model files are missing or unreadable. Reinstall the complete Laundry app.",
        "本次处理超时。请缩小文件后重试。": "Processing timed out. Try a smaller file.",
        "未能生成副本。": "No copies were generated.",
        "检查未完成。": "Inspection did not finish.",
        "引擎返回未知状态。": "The engine reported an unknown state.",
        "清洗请求未完成，请重试。": "The redaction request failed. Try again."
    ]
}
