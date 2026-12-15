import Foundation

/// What people call apps, folders and settings in the languages Tellwise ships
/// in (en, zh-Hans, zh-Hant, ja, ko, de, es, fr, it, pt-BR, ru), so `open` and
/// `quit` work whatever language the user speaks and whatever language macOS is
/// set to. Keys are matched after `key(_:)` normalisation.
public enum AppVocabulary {
    public enum Generic: Equatable, Sendable { case browser, mail, settings }

    /// A thing to open that is not an app: a folder or a System Settings pane.
    public enum Place: Equatable, Sendable {
        case folder(URL)
        case settingsPane(URL)
        public var url: URL {
            switch self {
            case .folder(let u), .settingsPane(let u): return u
            }
        }
    }

    // MARK: Normalisation

    private static let leadingWords = [
        "the ", "my ", "a ", "an ",
        "le ", "la ", "les ", "l'", "l’", "mon ", "ma ", "mes ",
        "el ", "los ", "las ", "mi ", "mis ",
        "il ", "lo ", "gli ", "i ", "il mio ", "la mia ", "i miei ", "le mie ",
        "o ", "os ", "as ", "meu ", "minha ", "meus ", "minhas ",
        "der ", "die ", "das ", "den ", "dem ", "mein ", "meine ", "meinen ",
        "мой ", "мою ", "моё ", "мои ",
        "我的", "我嘅", "내 ", "私の",
    ]
    private static let trailingWords = [
        " app", " application", ".app", "-app",
        " aplicación", " aplicativo", " applicazione", " anwendung", " приложение",
        " folder", " ordner", " dossier", " carpeta", " cartella", " pasta", " папка", " папку",
        "应用", "應用", "程序", "文件夹", "資料夾", "アプリ", "フォルダ", "앱", "폴더",
        "を", "을", "를",
    ]

    /// Lower-cased, trimmed, without articles, possessives, "app"/"folder" and
    /// Japanese/Korean object particles.
    public static func key(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’「」『』«»"))
            .lowercased()
        var changed = true
        while changed {
            changed = false
            for w in leadingWords where s.hasPrefix(w) && s.count > w.count {
                s = String(s.dropFirst(w.count)).trimmingCharacters(in: .whitespaces)
                changed = true
            }
            for w in trailingWords where s.hasSuffix(w) && s.count > w.count {
                s = String(s.dropLast(w.count)).trimmingCharacters(in: .whitespaces)
                changed = true
            }
        }
        return s
    }

    // MARK: Tables

    private static func table<T>(_ groups: [(T, [String])]) -> [String: T] {
        var out: [String: T] = [:]
        for (value, words) in groups {
            for w in words { out[w.lowercased()] = value }
        }
        return out
    }

    public static let generic: [String: Generic] = table([
        (.browser, [
            "browser", "web browser", "internet browser", "browsers",
            "浏览器", "网页浏览器", "瀏覽器", "網頁瀏覽器", "ブラウザ", "ブラウザー", "ウェブブラウザ",
            "브라우저", "웹 브라우저", "webbrowser", "navigateur", "navigateur web", "navegador",
            "navegador web", "navigatore", "браузер", "веб-браузер",
        ]),
        (.mail, [
            "email", "e-mail", "emails", "e-mails", "mail app", "inbox",
            "邮件", "邮箱", "电子邮件", "郵件", "電子郵件", "信箱", "メール", "電子メール",
            "이메일", "메일", "courriel", "courriels", "correo", "correo electrónico", "posta",
            "posta elettronica", "posteingang", "почта", "электронная почта", "почту",
        ]),
        (.settings, [
            "settings", "system settings", "system preferences", "preferences", "mac settings",
            "设置", "系统设置", "系统偏好设置", "偏好设置", "設定", "系統設定", "系統偏好設定",
            "システム設定", "システム環境設定", "설정", "시스템 설정", "시스템 환경설정", "환경설정",
            "einstellungen", "systemeinstellungen", "réglages", "réglages système",
            "préférences système", "paramètres", "configuración", "ajustes", "ajustes del sistema",
            "preferencias del sistema", "impostazioni", "impostazioni di sistema",
            "configurações", "ajustes do sistema", "preferências do sistema",
            "настройки", "системные настройки",
        ]),
    ])

    private static func home(_ path: String) -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(path)
    }

    private static func pane(_ id: String) -> URL {
        URL(string: "x-apple.systempreferences:\(id)")!
    }

    public static let places: [String: Place] = table([
        (.folder(home("Downloads")), [
            "downloads", "download", "下载", "下載", "ダウンロード", "다운로드", "téléchargements",
            "descargas", "scaricati", "transferências", "загрузки", "закачки",
        ]),
        (.folder(home("Desktop")), [
            "desktop", "桌面", "デスクトップ", "데스크탑", "데스크톱", "bureau", "escritorio",
            "scrivania", "schreibtisch", "mesa", "рабочий стол",
        ]),
        (.folder(home("Documents")), [
            "documents", "文稿", "文档", "文檔", "書類", "도큐멘트", "문서", "documentos",
            "documenti", "dokumente", "документы",
        ]),
        (.folder(home(".Trash")), [
            "trash", "bin", "recycle bin", "废纸篓", "垃圾桶", "回收站", "垃圾箱", "廢紙簍",
            "ゴミ箱", "휴지통", "corbeille", "papelera", "cestino", "papierkorb", "lixeira",
            "lixo", "корзина", "корзину",
        ]),
        (.folder(URL(fileURLWithPath: "/Applications")), [
            "applications", "apps folder", "应用程序", "應用程式", "アプリケーション",
            "응용 프로그램", "aplicaciones", "applicazioni", "programme", "aplicativos", "программы",
        ]),
        (.folder(FileManager.default.homeDirectoryForCurrentUser), [
            "home folder", "个人文件夹", "主目录", "個人專屬", "ホーム", "홈", "dossier personnel",
            "carpeta personal", "benutzerordner", "pasta pessoal", "домашняя папка",
        ]),
        (.settingsPane(pane("com.apple.wifi-settings-extension")), [
            "wifi", "wi-fi", "wlan", "wireless", "无线", "无线网", "无线网络", "無線網路",
            "ワイファイ", "와이파이", "무선", "вайфай", "вай-фай",
        ]),
        (.settingsPane(pane("com.apple.BluetoothSettings")), [
            "bluetooth", "蓝牙", "藍牙", "藍芽", "ブルートゥース", "블루투스", "блютуз", "блютус",
        ]),
        (.settingsPane(pane("com.apple.Sound-Settings.extension")), [
            "sound", "sounds", "volume", "audio", "声音", "音量", "聲音", "サウンド", "사운드",
            "소리", "음량", "son", "sonido", "suono", "ton", "som", "звук", "громкость",
        ]),
        (.settingsPane(pane("com.apple.Displays-Settings.extension")), [
            "display", "displays", "brightness", "monitor settings", "显示器", "亮度", "顯示器",
            "ディスプレイ", "明るさ", "디스플레이", "밝기", "écran", "écrans", "luminosité",
            "pantalla", "brillo", "schermo", "luminosità", "bildschirm", "monitore",
            "helligkeit", "tela", "brilho", "монитор", "мониторы", "яркость",
        ]),
        (.settingsPane(pane("com.apple.Notifications-Settings.extension")), [
            "notifications", "notification settings", "通知", "通知设置", "알림", "notificaciones",
            "notifiche", "mitteilungen", "benachrichtigungen", "notificações", "уведомления",
        ]),
        (.settingsPane(pane("com.apple.Battery-Settings.extension")), [
            "battery", "电池", "電池", "バッテリー", "배터리", "batterie", "batería", "batteria",
            "akku", "bateria", "аккумулятор", "батарея",
        ]),
        (.settingsPane(pane("com.apple.Network-Settings.extension")), [
            "network", "网络", "網路", "ネットワーク", "네트워크", "réseau", "red", "rete",
            "netzwerk", "rede", "сеть",
        ]),
        (.settingsPane(pane("com.apple.Keyboard-Settings.extension")), [
            "keyboard", "键盘", "鍵盤", "キーボード", "키보드", "clavier", "teclado", "tastiera",
            "tastatur", "клавиатура",
        ]),
        (.settingsPane(pane("com.apple.Appearance-Settings.extension")), [
            "appearance", "dark mode", "light mode", "外观", "深色模式", "暗黑模式", "浅色模式",
            "外觀", "深色", "外観", "ダークモード", "다크 모드", "다크모드", "apparence", "mode sombre",
            "apariencia", "modo oscuro", "aspetto", "modalità scura", "erscheinungsbild",
            "dunkelmodus", "aparência", "modo escuro", "оформление", "тёмная тема", "темная тема",
        ]),
    ])

    /// Localised and colloquial names -> the app's English bundle name.
    public static let appNames: [String: String] = table([
        ("Finder", ["访达", "文件", "ファインダー", "파인더"]),
        ("Photos", ["照片", "相册", "相簿", "写真", "사진", "fotos", "foto", "фото"]),
        ("Notes", ["备忘录", "记事本", "備忘錄", "メモ", "메모", "notizen", "notas", "note", "заметки"]),
        ("Calendar", ["日历", "行事曆", "カレンダー", "캘린더", "달력", "kalender", "calendario",
                      "calendrier", "calendário", "календарь"]),
        ("Messages", ["信息", "短信", "訊息", "メッセージ", "메시지", "nachrichten", "mensajes",
                      "messaggi", "mensagens", "сообщения"]),
        ("Music", ["音乐", "音樂", "ミュージック", "음악", "musik", "música", "musique", "musica", "музыка"]),
        ("Maps", ["地图", "地圖", "マップ", "지도", "karten", "mapas", "plans", "mappe", "карты"]),
        ("Calculator", ["计算器", "計算機", "계산기", "rechner", "calculadora", "calculette",
                        "calculatrice", "calcolatrice", "калькулятор"]),
        ("Terminal", ["终端", "終端機", "ターミナル", "터미널", "терминал"]),
        ("Reminders", ["提醒事项", "提醒事項", "リマインダー", "미리 알림", "erinnerungen",
                       "recordatorios", "rappels", "promemoria", "lembretes", "напоминания"]),
        ("Contacts", ["通讯录", "联系人", "聯絡人", "連絡先", "연락처", "kontakte", "contactos",
                      "contatti", "contatos", "контакты"]),
        ("Preview", ["预览", "預覽程式", "プレビュー", "미리보기", "vorschau", "vista previa", "aperçu",
                     "anteprima", "pré-visualização", "просмотр"]),
        ("Clock", ["时钟", "時鐘", "時計", "시계", "uhr", "reloj", "horloge", "orologio", "relógio", "часы"]),
        ("Weather", ["天气", "天氣", "天気", "날씨", "wetter", "tiempo", "météo", "meteo", "погода"]),
        ("Podcasts", ["播客", "ポッドキャスト", "팟캐스트", "подкасты"]),
        ("App Store", ["应用商店", "應用程式商店", "アップストア", "앱 스토어", "앱스토어"]),
        ("Activity Monitor", ["活动监视器", "活動監視器", "アクティビティモニタ", "활성 상태 보기",
                              "aktivitätsanzeige", "monitor de actividad", "moniteur d’activité",
                              "moniteur d'activité", "monitoraggio attività", "monitor de atividade",
                              "мониторинг системы", "task manager"]),
        ("Screenshot", ["截屏", "截圖", "スクリーンショット", "스크린샷", "bildschirmfoto",
                        "captura de pantalla", "capture d’écran", "istantanea schermo", "снимок экрана"]),
        ("TextEdit", ["文本编辑", "文字編輯", "テキストエディット", "텍스트 편집기"]),
        ("Keychain Access", ["钥匙串", "钥匙串访问", "鑰匙圈存取", "キーチェーンアクセス", "키체인 접근"]),
        ("Dictionary", ["词典", "字典", "辭典", "辞書", "사전", "wörterbuch", "diccionario",
                        "dictionnaire", "dizionario", "dicionário", "словарь"]),
        ("FaceTime", ["facetime通话", "フェイスタイム", "페이스타임"]),
        ("Safari", ["苹果浏览器", "サファリ", "사파리", "сафари"]),
        ("Google Chrome", ["chrome", "谷歌浏览器", "谷歌瀏覽器", "クローム", "크롬", "хром", "гугл хром"]),
        ("Microsoft Edge", ["edge", "微软浏览器"]),
        ("Firefox", ["火狐", "火狐浏览器", "ファイアフォックス", "파이어폭스", "файрфокс"]),
        ("Visual Studio Code", ["vscode", "vs code", "vs-code"]),
        ("Microsoft PowerPoint", ["powerpoint", "ppt"]),
        ("WeChat", ["微信", "ウィーチャット", "위챗"]),
        ("WeCom", ["企业微信", "企業微信"]),
        ("Lark", ["飞书", "飛書"]),
        ("DingTalk", ["钉钉", "釘釘"]),
        ("QQ", ["qq"]),
        ("NeteaseMusic", ["网易云音乐", "网易云"]),
    ])

    // MARK: Lookups

    public static func genericKind(_ raw: String) -> Generic? { generic[key(raw)] }
    public static func place(_ raw: String) -> Place? { places[key(raw)] }
    public static func appName(_ raw: String) -> String? { appNames[key(raw)] }
}
