#include "globalhotkey.h"

#include <QCoreApplication>

#include <windows.h>

#include <utility>

namespace {
constexpr int hotkeyId = 1;
}

GlobalHotkey::GlobalHotkey(QObject *parent) : QObject(parent)
{
    QCoreApplication::instance()->installNativeEventFilter(this);
}

GlobalHotkey::~GlobalHotkey()
{
    unregisterKey();
}

void GlobalHotkey::unregisterKey()
{
    if (std::exchange(m_registered, false))
        UnregisterHotKey(nullptr, hotkeyId);
}

bool GlobalHotkey::registerKey(const HotkeySpec &spec)
{
    unregisterKey();
    UINT modifiers = MOD_NOREPEAT;
    if (spec.modifiers & Qt::ControlModifier) modifiers |= MOD_CONTROL;
    if (spec.modifiers & Qt::AltModifier)     modifiers |= MOD_ALT;
    if (spec.modifiers & Qt::ShiftModifier)   modifiers |= MOD_SHIFT;
    if (spec.modifiers & Qt::MetaModifier)    modifiers |= MOD_WIN;
    // Letters and digits are their own virtual key codes.
    m_registered = RegisterHotKey(nullptr, hotkeyId, modifiers, spec.key);
    return m_registered;
}

bool GlobalHotkey::nativeEventFilter(const QByteArray &, void *message, qintptr *)
{
    const MSG *msg = static_cast<MSG *>(message);
    if (msg->message != WM_HOTKEY || msg->wParam != hotkeyId)
        return false;
    emit triggered();
    return true;
}
