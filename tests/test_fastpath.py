"""The instant open/quit path: one app, any supported language, nothing else."""
import pytest

from freefall.server.fastpath import fast_app_command as fast


@pytest.mark.parametrize(
    "text, line",
    [
        ("close the browser", 'quit "browser"'),
        ("please open notes", 'open "notes"'),
        ("open google.com", 'open "google.com"'),
        ("关闭浏览器", 'quit "浏览器"'),
        ("帮我打开设置", 'open "设置"'),
        ("打开微信吧", 'open "微信"'),
        ("關閉瀏覽器", 'quit "瀏覽器"'),
        ("ブラウザを閉じて", 'quit "ブラウザ"'),
        ("Chromeを開いてください", 'open "Chrome"'),
        ("크롬 열어줘", 'open "크롬"'),
        ("브라우저 닫아줘", 'quit "브라우저"'),
        ("Browser schließen", 'quit "Browser"'),
        ("öffne Safari", 'open "Safari"'),
        ("cierra el navegador", 'quit "el navegador"'),
        ("ouvre Safari", 'open "Safari"'),
        ("apri Chrome", 'open "Chrome"'),
        ("feche o navegador", 'quit "o navegador"'),
        ("закрой браузер", 'quit "браузер"'),
    ],
)
def test_one_app_requests_go_straight_to_the_app(text, line):
    assert fast(text) == line


@pytest.mark.parametrize(
    "text",
    [
        # windows, tabs, dialogs: close means cmd+w / escape, not quit
        "close this window", "close the tab", "close the dialog", "关闭窗口", "タブを閉じて",
        "탭 닫아줘", "schließe das Fenster", "cierra la pestaña", "ferme l'onglet",
        "chiudi la scheda", "feche a aba", "закрой вкладку",
        # pronouns and everything
        "close it", "close everything", "quit all apps", "これを閉じて", "switch to the previous app",
        # toggles: 打开蓝牙 means turn Bluetooth on
        "close wifi", "关闭蓝牙", "打开蓝牙", "關掉聲音", "블루투스 켜줘", "turn off wifi",
        # several steps
        "open Safari and search cats", "打开微信然后发消息",
    ],
)
def test_everything_else_goes_to_the_planner(text):
    assert fast(text) is None
