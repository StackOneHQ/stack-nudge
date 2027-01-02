#include "globalhotkey.h"

#include <QAbstractNativeEventFilter>
#include <QCoreApplication>

#include <windows.h>

#include <utility>

struct GlobalHotkey::Platform : QAbstractNativeEventFilter
{
    Platform(GlobalHotkey *hotkey, int id) : hotkey(hotkey), id(id) {}

    bool nativeEventFilter(const QByteArray &, void *message, qintptr *) override
    {
        const MSG *msg = static_cast<MSG *>(message);
        if (msg->message != WM_HOTKEY || int(msg->wParam) != id)
            return false;
        emit hotkey->triggered();
        return true;
    }

    GlobalHotkey *const hotkey;
    const int id;
    bool registered = false;
};

GlobalHotkey::GlobalHotkey(int id, QObject *parent) : QObject(parent), m_platform(std::make_unique<Platform>(this, id))
{
    QCoreApplication::instance()->installNativeEventFilter(m_platform.get());
}

GlobalHotkey::~GlobalHotkey()
{
    unregisterKey();
}

bool GlobalHotkey::isAvailable()
{
    return true;
}

void GlobalHotkey::unregisterKey()
{
    if (std::exchange(m_platform->registered, false))
        UnregisterHotKey(nullptr, m_platform->id);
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
    m_platform->registered = RegisterHotKey(nullptr, m_platform->id, modifiers, spec.key);
    return m_platform->registered;
}
