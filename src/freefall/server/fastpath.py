"""Instant `open "..."` / `quit "..."` for one-app requests, in every UI language.

"Open Chrome", "打开微信", "Chromeを開いて", "크롬 닫아줘", "Safari schließen",
"cierra el navegador" skip the vision planner and go straight to the app,
which resolves the name (any language, generic words like "browser",
folders, settings panes; see app/Sources/FreefallClient/AppVocabulary.swift).

Anything that is not plainly one app falls through to the planner: several
steps, a window/tab/dialog, a pronoun, or a system toggle ("打开蓝牙" means
turn Bluetooth on, not open an app). If the app can't resolve the name, the
session also falls back to the planner, so a miss here costs one round trip.
"""
from __future__ import annotations

import re

_PUNCT = "。.!！?？,，、 \t"

# Politeness that wraps the request, by language.
_POLITE_PREFIX = re.compile(
    r"^(?:帮我|幫我|请|請|麻烦|麻煩|给我|給我|"
    r"please|can you|could you|would you|"
    r"bitte|kannst du|könntest du|"
    r"por favor|puedes|podrías|pode|você pode|"
    r"s'il te plaît|s’il te plaît|s'il vous plaît|peux-tu|pouvez-vous|"
    r"per favore|puoi|potresti|"
    r"пожалуйста|можешь)\s*[,，]?\s*",
    re.I,
)
_POLITE_SUFFIX = re.compile(
    r"\s*(?:please|bitte|por favor|s'il te plaît|s’il te plaît|s'il vous plaît|"
    r"per favore|пожалуйста|吧|一下|ください|下さい|ちょうだい|주세요|줘요|줘|요)$",
    re.I,
)

# Verb before the app: English, Chinese, German, Spanish, French, Italian,
# Portuguese, Russian. Latin verbs need a following space.
_OPEN_PREFIX = re.compile(
    r"^(?:(?:打开|打開|启动|啟動|切换到|切換到|切到|运行|運行)\s*|"
    r"(?:open|launch|start|switch to|bring up|"
    r"öffne|öffnen sie|starte|wechsle zu|"
    r"abre|abrir|abra|inicia|iniciar|inicie|lanza|cambia a|"
    r"ouvre|ouvrir|ouvrez|lance|lancer|lancez|démarre|passe à|passe sur|"
    r"apri|aprire|avvia|avviare|lancia|passa a|"
    r"abrir o|abra o|abre o|mude para|troque para|"
    r"открой|откройте|открыть|запусти|запустите|запустить|переключись на|перейди в)\s+)(.+)$",
    re.I,
)
_QUIT_PREFIX = re.compile(
    r"^(?:(?:退出|关闭|关掉|關閉|關掉|结束|結束)\s*|"
    r"(?:quit|close|exit|"
    r"schließe|schließen sie|beende|beenden sie|"
    r"cierra|cerrar|cierre|sal de|salir de|"
    r"ferme|fermer|fermez|quitte|quitter|quittez|"
    r"chiudi|chiudere|esci da|"
    r"feche|fecha|fechar|saia do|saia da|sair do|sair da|"
    r"закрой|закройте|закрыть|выйди из|выйти из)\s+)(.+)$",
    re.I,
)
# Verb after the app: Japanese, Korean, German infinitive.
_OPEN_SUFFIX = re.compile(
    r"^(.+?)\s*(?:を|을|를)?\s*(?:開いて|開く|開け|起動して|起動|に切り替えて|"
    r"열어|열기|실행해|실행|켜서 열어)$|^(.+?)\s+(?:öffnen|starten)$",
    re.I,
)
_QUIT_SUFFIX = re.compile(
    r"^(.+?)\s*(?:を|을|를)?\s*(?:閉じて|閉じる|終了して|終了|"
    r"닫아|닫기|종료해|종료)$|^(.+?)\s+(?:schließen|beenden)$",
    re.I,
)

# Several steps: not one app command.
_CONNECTORS = (
    "然后", "並且", "并且", "接着", "再", "并", "和", "跟",
    "そして", "してから", "て、", "그리고", "하고", "다음",
    "，", ",", ";", "；", "\n",
)
_CONNECTOR_WORDS = re.compile(
    r"\b(?:and|then|to|for|in|with|und|dann|y|luego|después|et|puis|e|poi|depois|и|потом|затем)\b",
    re.I,
)

# Things inside an app (close this tab) or system toggles (打开蓝牙 = turn on).
_NOT_APPS_CJK = (
    "窗口", "視窗", "标签", "標籤", "分頁", "页面", "頁面", "网页", "網頁", "文件", "檔案", "文档", "文檔",
    "弹窗", "彈窗", "对话框", "對話框", "菜单", "選單", "侧边栏", "側邊欄", "通知",
    "这个", "這個", "那个", "那個", "当前", "當前", "所有", "全部", "一切", "上一个", "上一個",
    "里的", "中的", "裡的", "搜索", "搜尋", "查", "找", "写", "寫", "发", "發", "给", "給", "点", "點",
    "蓝牙", "藍牙", "藍芽", "声音", "聲音", "音量", "静音", "靜音", "无线", "無線", "深色", "亮度", "勿扰", "勿擾",
    "ウィンドウ", "タブ", "ページ", "ファイル", "ダイアログ", "メニュー", "これ", "それ", "全部", "前の",
    "ブルートゥース", "音量", "ミュート", "ダークモード",
    "창", "탭", "페이지", "파일", "대화상자", "메뉴", "알림", "팝업", "이거", "그거", "모두", "전부", "이전",
    "블루투스", "와이파이", "소리", "음량", "다크 모드",
)
_NOT_APPS_WORDS = re.compile(
    r"\b(?:window|windows|tab|tabs|page|file|files|dialog|popup|pop-up|sidebar|menu|notification|notifications|"
    r"it|this|that|everything|all|previous|last|current|"
    r"wifi|wi-fi|bluetooth|sound|volume|mute|dark mode|light mode|brightness|do not disturb|"
    r"fenster|seite|datei|menü|mitteilungen|alles|alle|vorherige|ton|lautstärke|"
    r"ventana|pestaña|página|archivo|diálogo|menú|notificaciones|esto|eso|todo|todos|anterior|sonido|"
    r"fenêtre|onglet|fichier|dialogue|notifications|ça|cela|tout|tous|précédent|son|"
    r"finestra|scheda|pagina|dialogo|notifiche|questo|quello|tutto|tutti|precedente|suono|"
    r"janela|aba|guia|arquivo|isso|isto|tudo|som|"
    r"окно|вкладку|вкладка|страницу|файл|меню|уведомления|это|всё|все|предыдущее|звук|блютуз|вайфай)\b",
    re.I,
)


def _strip_polite(s: str) -> str:
    prev = None
    while prev != s:
        prev = s
        s = _POLITE_PREFIX.sub("", s).strip(_PUNCT)
        s = _POLITE_SUFFIX.sub("", s).strip(_PUNCT)
    return s


def _clean_target(target: str) -> str:
    target = target.strip().strip("\"'“”‘’「」『』«»").strip(_PUNCT)
    low = target.lower()
    for art in ("the ", "my "):
        if low.startswith(art):
            target, low = target[len(art):].strip(), low[len(art):].strip()
    if low.endswith(" app"):
        target = target[:-4].strip()
    return target


def fast_app_command(text: str) -> str | None:
    """Return an instant `open "..."` / `quit "..."` line for pure single-app commands."""
    s = (text or "").strip().strip(_PUNCT)
    if not s or len(s) > 60:
        return None
    s = _strip_polite(s)
    verb = target = None
    for v, rx in (("open", _OPEN_PREFIX), ("quit", _QUIT_PREFIX), ("open", _OPEN_SUFFIX), ("quit", _QUIT_SUFFIX)):
        if m := rx.match(s):
            verb, target = v, next(g for g in m.groups() if g)
            break
    if not verb or not target:
        return None
    target = _clean_target(target)
    if not target or len(target) > 32 or not target.isprintable():
        return None
    if any(tok in target for tok in _CONNECTORS) or _CONNECTOR_WORDS.search(target):
        return None
    if any(tok in target for tok in _NOT_APPS_CJK) or _NOT_APPS_WORDS.search(target):
        return None
    safe = target.replace("\\", "\\\\").replace('"', '\\"')
    return f'{verb} "{safe}"'
