#include "globalhotkey.h"

#include <Carbon/Carbon.h>

#include <QHash>

#include <utility>

namespace {

constexpr OSType signature = 'SNDG';

// By where they are on a US keyboard.
const QHash<char16_t, UInt32> &keyCodes()
{
    static const QHash<char16_t, UInt32> codes{
        {u'A', kVK_ANSI_A}, {u'B', kVK_ANSI_B}, {u'C', kVK_ANSI_C}, {u'D', kVK_ANSI_D}, {u'E', kVK_ANSI_E}, {u'F', kVK_ANSI_F},
        {u'G', kVK_ANSI_G}, {u'H', kVK_ANSI_H}, {u'I', kVK_ANSI_I}, {u'J', kVK_ANSI_J}, {u'K', kVK_ANSI_K}, {u'L', kVK_ANSI_L},
        {u'M', kVK_ANSI_M}, {u'N', kVK_ANSI_N}, {u'O', kVK_ANSI_O}, {u'P', kVK_ANSI_P}, {u'Q', kVK_ANSI_Q}, {u'R', kVK_ANSI_R},
        {u'S', kVK_ANSI_S}, {u'T', kVK_ANSI_T}, {u'U', kVK_ANSI_U}, {u'V', kVK_ANSI_V}, {u'W', kVK_ANSI_W}, {u'X', kVK_ANSI_X},
        {u'Y', kVK_ANSI_Y}, {u'Z', kVK_ANSI_Z}, {u'0', kVK_ANSI_0}, {u'1', kVK_ANSI_1}, {u'2', kVK_ANSI_2}, {u'3', kVK_ANSI_3},
        {u'4', kVK_ANSI_4}, {u'5', kVK_ANSI_5}, {u'6', kVK_ANSI_6}, {u'7', kVK_ANSI_7}, {u'8', kVK_ANSI_8}, {u'9', kVK_ANSI_9}};
    return codes;
}

}

struct GlobalHotkey::Platform
{
    // Each of the app's handlers is told about all of its hotkeys.
    static OSStatus pressed(EventHandlerCallRef, EventRef event, void *context)
    {
        auto *self = static_cast<Platform *>(context);
        EventHotKeyID which{};
        GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, nullptr, sizeof which, nullptr, &which);
        if (which.signature != signature || which.id != self->id)
            return eventNotHandledErr;
        // Not from inside the handler, which whatever it opens would hold up.
        QMetaObject::invokeMethod(self->hotkey, &GlobalHotkey::triggered, Qt::QueuedConnection);
        return noErr;
    }

    GlobalHotkey *hotkey;
    UInt32 id;
    EventHandlerRef handler = nullptr;
    EventHotKeyRef key = nullptr;
};

GlobalHotkey::GlobalHotkey(int id, QObject *parent)
    : QObject(parent), m_platform(new Platform{this, UInt32(id)})
{
    const EventTypeSpec type{kEventClassKeyboard, kEventHotKeyPressed};
    InstallEventHandler(GetApplicationEventTarget(), &Platform::pressed, 1, &type, m_platform.get(), &m_platform->handler);
}

GlobalHotkey::~GlobalHotkey()
{
    unregisterKey();
    if (m_platform->handler)
        RemoveEventHandler(m_platform->handler);
}

bool GlobalHotkey::isAvailable()
{
    return true;
}

void GlobalHotkey::unregisterKey()
{
    if (EventHotKeyRef key = std::exchange(m_platform->key, nullptr))
        UnregisterEventHotKey(key);
}

bool GlobalHotkey::registerKey(const HotkeySpec &spec)
{
    unregisterKey();
    if (!keyCodes().contains(spec.key))
        return false;
    // Qt calls ⌘ Control and the Control key Meta.
    UInt32 modifiers = 0;
    if (spec.modifiers & Qt::ControlModifier) modifiers |= cmdKey;
    if (spec.modifiers & Qt::MetaModifier)    modifiers |= controlKey;
    if (spec.modifiers & Qt::AltModifier)     modifiers |= optionKey;
    if (spec.modifiers & Qt::ShiftModifier)   modifiers |= shiftKey;
    return RegisterEventHotKey(keyCodes()[spec.key], modifiers, EventHotKeyID{signature, m_platform->id},
                               GetApplicationEventTarget(), 0, &m_platform->key) == noErr;
}
