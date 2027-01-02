#include "selectedtext.h"

#include "com.h"
#include "processchain.h"

#include <QClipboard>
#include <QGuiApplication>
#include <QMimeData>
#include <QTimer>

#include <windows.h>

#include <uiautomation.h>

#include <memory>

namespace {

QString askApp()
{
    Com<IUIAutomation> automation;
    if (FAILED(CoCreateInstance(__uuidof(CUIAutomation), nullptr, CLSCTX_INPROC_SERVER, __uuidof(IUIAutomation),
                                reinterpret_cast<void **>(automation.out()))))
        return {};
    Com<IUIAutomationElement> focused;
    Com<IUIAutomationTextPattern> text;
    Com<IUIAutomationTextRangeArray> ranges;
    if (FAILED(automation->GetFocusedElement(focused.out())) || !focused
        || FAILED(focused->GetCurrentPatternAs(UIA_TextPatternId, __uuidof(IUIAutomationTextPattern),
                                               reinterpret_cast<void **>(text.out()))) || !text
        || FAILED(text->GetSelection(ranges.out())) || !ranges)
        return {};
    int count = 0;
    ranges->get_Length(&count);
    QString selected;
    for (int i = 0; i < count; ++i) {
        Com<IUIAutomationTextRange> range;
        BSTR part = nullptr;
        if (SUCCEEDED(ranges->GetElement(i, range.out())) && SUCCEEDED(range->GetText(100'000, &part)) && part) {
            selected += QString::fromWCharArray(part, SysStringLen(part));
            SysFreeString(part);
        }
    }
    return selected.trimmed();
}

bool canCopyFrom(HWND window)
{
    wchar_t type[64] = {};
    GetClassNameW(window, type, 64);
    DWORD pid = 0;
    GetWindowThreadProcessId(window, &pid);
    return pid && QString::fromWCharArray(type) != "ConsoleWindowClass" && !isTerminalProcess(pid, {
        // Nothing agents are found in, but with a terminal in them all the same.
        "windsurf.exe", "devenv.exe", "idea64.exe", "pycharm64.exe", "webstorm64.exe", "goland64.exe", "rider64.exe",
        "clion64.exe", "phpstorm64.exe", "rubymine64.exe", "studio64.exe", "fleet.exe", "conemu64.exe", "conemu.exe",
        "tabby.exe", "putty.exe", "kitty.exe", "mobaxterm.exe", "rio.exe", "ghostty.exe", "vcxsrv.exe", "msrdc.exe"});
}

void pressCopy()
{
    INPUT keys[4] = {};
    for (INPUT &key : keys)
        key.type = INPUT_KEYBOARD;
    keys[0].ki.wVk = keys[3].ki.wVk = VK_CONTROL;
    keys[1].ki.wVk = keys[2].ki.wVk = 'C';
    keys[2].ki.dwFlags = keys[3].ki.dwFlags = KEYEVENTF_KEYUP;
    SendInput(4, keys, sizeof(INPUT));
}

bool isHeld(int key)
{
    return GetAsyncKeyState(key) & 0x8000;
}

// Every 20 ms, until `ready` or for at most `ms`.
void waitFor(QObject *context, int ms, std::function<bool()> ready, std::function<void(bool)> done)
{
    auto *timer = new QTimer(context);
    auto left = std::make_shared<int>(ms / 20);
    QObject::connect(timer, &QTimer::timeout, context, [timer, left, ready = std::move(ready), done = std::move(done)] {
        const bool isReady = ready();
        if (!isReady && --*left > 0)
            return;
        timer->stop();
        timer->deleteLater();
        done(isReady);
    });
    timer->start(20);
}

}

void SelectedText::read(QObject *context, std::function<void(const QString &)> done)
{
    const HWND window = GetForegroundWindow();
    DWORD pid = 0;
    GetWindowThreadProcessId(window, &pid);
    // Asking ourselves would wait for an answer only this thread can give.
    if (!window || pid == GetCurrentProcessId()) {
        done({});
        return;
    }
    if (const QString selected = askApp(); !selected.isEmpty() || !canCopyFrom(window)) {
        done(selected);
        return;
    }
    // Only text can be put back as it was.
    const QMimeData *held = QGuiApplication::clipboard()->mimeData();
    if (held && !held->formats().isEmpty() && (!held->hasText() || held->hasImage() || held->hasUrls())) {
        done({});
        return;
    }
    const QString text = held ? held->text() : QString();
    const QString html = held ? held->html() : QString();
    // The shortcut's own keys would make it some other combination.
    const auto released = [] { return !isHeld(VK_CONTROL) && !isHeld(VK_MENU) && !isHeld(VK_SHIFT) && !isHeld(VK_LWIN) && !isHeld(VK_RWIN); };
    waitFor(context, 1500, released, [=](bool isReleased) {
        if (!isReleased || GetForegroundWindow() != window) {
            done({});
            return;
        }
        const DWORD before = GetClipboardSequenceNumber();
        pressCopy();
        waitFor(context, 400, [before] { return GetClipboardSequenceNumber() != before; }, [=](bool copied) {
            if (!copied) {
                done({});
                return;
            }
            const QString selected = QGuiApplication::clipboard()->text().trimmed();
            auto *original = new QMimeData;
            if (!text.isEmpty())
                original->setText(text);
            if (!html.isEmpty())
                original->setHtml(html);
            QGuiApplication::clipboard()->setMimeData(original);
            done(selected);
        });
    });
}
