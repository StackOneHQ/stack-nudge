#include "keyactions.h"

#include <QStringList>

namespace {

Qt::KeyboardModifiers relevant(Qt::KeyboardModifiers modifiers)
{
    return modifiers & (Qt::ControlModifier | Qt::AltModifier | Qt::ShiftModifier | Qt::MetaModifier);
}

// ↑ ↓ and Ctrl+↑ ↓, which every page shares.
std::optional<Keys::Action> movement(int key, Qt::KeyboardModifiers modifiers)
{
    if (modifiers == Qt::NoModifier) {
        if (key == Qt::Key_Up)   return Keys::Action::MoveUp;
        if (key == Qt::Key_Down) return Keys::Action::MoveDown;
    } else if (modifiers == Qt::ControlModifier) {
        if (key == Qt::Key_Up)   return Keys::Action::JumpFirst;
        if (key == Qt::Key_Down) return Keys::Action::JumpLast;
    }
    return std::nullopt;
}

bool isReturn(int key)
{
    return key == Qt::Key_Return || key == Qt::Key_Enter;
}

}

std::optional<Keys::Action> Keys::global(int key, Qt::KeyboardModifiers modifiers, Focus focus)
{
    modifiers = relevant(modifiers);
    if (focus.recording) {
        if (key == Qt::Key_Escape && modifiers == Qt::NoModifier)
            return Action::CancelField;
        return std::nullopt;
    }
    if (key == Qt::Key_Escape)
        return focus.field || focus.menu ? Action::CancelField : Action::Hide;
    if (focus.field && focus.fieldEmpty && key == Qt::Key_Backspace && modifiers == Qt::NoModifier)
        return Action::CancelField;
    if (modifiers == Qt::ControlModifier) {
        if (key == Qt::Key_Left)  return Action::PreviousTab;
        if (key == Qt::Key_Right) return Action::NextTab;
        if (key == Qt::Key_Comma) return Action::OpenSettings;
    }
    return std::nullopt;
}

int Keys::tabNumber(int key, Qt::KeyboardModifiers modifiers)
{
    return relevant(modifiers) == Qt::ControlModifier && key >= Qt::Key_1 && key <= Qt::Key_9 ? key - Qt::Key_1 : -1;
}

std::optional<Keys::Action> Keys::events(int key, Qt::KeyboardModifiers modifiers, bool isRepeat)
{
    modifiers = relevant(modifiers);
    if (const auto move = movement(key, modifiers))
        return move;
    if (modifiers == Qt::ShiftModifier && key == Qt::Key_S)
        return isRepeat ? Action::Swallow : Action::Snooze15;
    if (modifiers != Qt::NoModifier)
        return std::nullopt;

    // Everything below acts on an event, and the next one slides into its
    // place: a held key must not run on and answer that too.
    if (isRepeat)
        return Action::Swallow;
    switch (key) {
    case Qt::Key_Return:
    case Qt::Key_Enter:     return Action::Primary;
    case Qt::Key_O:         return Action::OpenTerminal;
    case Qt::Key_Backspace:
    case Qt::Key_Delete:
    case Qt::Key_R:         return Action::Dismiss;
    case Qt::Key_S:         return Action::Snooze5;
    case Qt::Key_M:         return Action::Mute;
    case Qt::Key_U:         return Action::ToggleRead;
    case Qt::Key_A:         return Action::MarkAllRead;
    case Qt::Key_H:         return Action::History;
    case Qt::Key_Space:     return Action::ToggleExpanded;
    case Qt::Key_Right:     return Action::Expand;
    case Qt::Key_Left:      return Action::Collapse;
    case Qt::Key_C:         return Action::ClearFeed;
    case Qt::Key_F:         return Action::FocusChips;
    default:                return std::nullopt;
    }
}

std::optional<Keys::Action> Keys::chips(int key, Qt::KeyboardModifiers modifiers, bool isRepeat)
{
    modifiers = relevant(modifiers);
    if (modifiers & ~Qt::KeyboardModifiers(Qt::ShiftModifier))
        return std::nullopt;
    if (isReturn(key) && modifiers == Qt::ShiftModifier)
        return isRepeat ? Action::Swallow : Action::OnlyChip;
    if (modifiers != Qt::NoModifier)
        return Action::Swallow;
    if (key == Qt::Key_Left)  return Action::PreviousChip;
    if (key == Qt::Key_Right) return Action::NextChip;
    if (isRepeat)             return Action::Swallow;
    if (key == Qt::Key_F || key == Qt::Key_Down)
        return Action::LeaveChips;
    return isReturn(key) || key == Qt::Key_Space ? Action::ToggleChip : Action::Swallow;
}

// Typing searches, so this page has no single-letter commands.
std::optional<Keys::Action> Keys::history(int key, Qt::KeyboardModifiers modifiers, bool isRepeat, const QString &text)
{
    modifiers = relevant(modifiers);
    if (const auto move = movement(key, modifiers))
        return move;
    if (modifiers & ~Qt::KeyboardModifiers(Qt::ShiftModifier))
        return std::nullopt;
    if (key == Qt::Key_Left)
        return Action::Back;
    if (isReturn(key))
        return isRepeat ? Action::Swallow : Action::Primary;
    if (key == Qt::Key_Slash)
        return Action::FocusFilter;
    if (!text.isEmpty() && text.front().isPrint() && !text.front().isSpace())
        return Action::TypeInFilter;
    return Action::Swallow;
}

std::optional<Keys::Action> Keys::sessions(int key, Qt::KeyboardModifiers modifiers, bool isRepeat)
{
    modifiers = relevant(modifiers);
    if (const auto move = movement(key, modifiers))
        return move;
    // No confirmation, so not the bare key, and never from holding it.
    if (modifiers == Qt::ControlModifier && (key == Qt::Key_Backspace || key == Qt::Key_Delete))
        return isRepeat ? Action::Swallow : Action::Kill;
    if (modifiers != Qt::NoModifier)
        return std::nullopt;
    if (isRepeat)
        return Action::Swallow;
    if (isReturn(key))      return Action::Primary;
    if (key == Qt::Key_N)   return Action::Rename;
    if (key == Qt::Key_M)   return Action::Mute;
    if (key == Qt::Key_O)   return Action::Resume;
    if (key == Qt::Key_T)   return Action::NewSession;
    return Action::Swallow;
}

std::optional<Keys::Action> Keys::usage(int key, Qt::KeyboardModifiers modifiers, bool isRepeat, bool onGraph)
{
    modifiers = relevant(modifiers);
    if (const auto move = movement(key, modifiers))
        return move;
    if (modifiers != Qt::NoModifier)
        return std::nullopt;
    if (isRepeat)
        return Action::Swallow;
    if (key == Qt::Key_R)               return Action::Refresh;
    if (key == Qt::Key_P && !onGraph)   return Action::TogglePolling;
    if (key == Qt::Key_Right)           return Action::StepForward;
    if (isReturn(key) && !onGraph)      return Action::StepForward;
    if (key == Qt::Key_Left && onGraph) return Action::StepBack;
    if (key == Qt::Key_W && onGraph)    return Action::CycleWindow;
    return Action::Swallow;
}

std::optional<Keys::Action> Keys::outcomes(int key, Qt::KeyboardModifiers modifiers, bool isRepeat, bool onTickets)
{
    modifiers = relevant(modifiers);
    if (const auto move = movement(key, modifiers))
        return move;
    if (modifiers != Qt::NoModifier)
        return std::nullopt;
    if (isRepeat)
        return Action::Swallow;
    if (!onTickets) {
        if (key == Qt::Key_W)
            return Action::CycleWindow;
        return key == Qt::Key_Right || isReturn(key) ? Action::Enter : Action::Swallow;
    }
    if (key == Qt::Key_Left)
        return Action::Back;
    if (key == Qt::Key_Backspace || key == Qt::Key_Delete)
        return Action::Dismiss;
    return isReturn(key) ? Action::Primary : Action::Swallow;
}

std::optional<Keys::Action> Keys::pullRequests(int key, Qt::KeyboardModifiers modifiers, bool isRepeat)
{
    modifiers = relevant(modifiers);
    if (const auto move = movement(key, modifiers))
        return move;
    if (modifiers != Qt::NoModifier)
        return std::nullopt;
    return isReturn(key) && !isRepeat ? Action::Primary : Action::Swallow;
}

std::optional<Keys::Action> Keys::phrases(int key, Qt::KeyboardModifiers modifiers, bool isRepeat)
{
    modifiers = relevant(modifiers);
    if (const auto move = movement(key, modifiers))
        return move;
    if (modifiers == Qt::ControlModifier && (key == Qt::Key_Backspace || key == Qt::Key_Delete))
        return isRepeat ? Action::Swallow : Action::RemovePhrase;
    if (modifiers != Qt::NoModifier)
        return std::nullopt;
    if (isRepeat)
        return Action::Swallow;
    if (key == Qt::Key_Left)  return Action::Back;
    if (key == Qt::Key_Space) return Action::TogglePhrase;
    if (key == Qt::Key_Slash) return Action::AddPhrase;
    return Action::Swallow;
}

Keys::Action Keys::menu(int key, Qt::KeyboardModifiers modifiers, bool isRepeat)
{
    modifiers = relevant(modifiers);
    if (const auto move = movement(key, modifiers))
        return *move;
    return modifiers == Qt::NoModifier && isReturn(key) && !isRepeat ? Action::Primary : Action::Swallow;
}

std::optional<Keys::Action> Keys::settings(int key, Qt::KeyboardModifiers modifiers, bool isRepeat,
                                           bool inRows, bool picking)
{
    modifiers = relevant(modifiers);
    // Qt reports ⇧Tab as its own key.
    if (key == Qt::Key_Backtab)
        return inRows ? Action::MoveUp : Action::Swallow;
    if (const auto move = movement(key, modifiers))
        return move;
    if (modifiers != Qt::NoModifier)
        return std::nullopt;
    const bool acts = isReturn(key) || key == Qt::Key_Space;
    if (!inRows) {
        if (key == Qt::Key_Right || key == Qt::Key_Tab || isReturn(key))
            return isRepeat ? Action::Swallow : Action::Enter;
        return Action::Swallow;
    }
    if (key == Qt::Key_Tab)
        return Action::MoveDown;
    if (key == Qt::Key_Left)
        return picking ? Action::StepBack : Action::Back;
    if (key == Qt::Key_Right)
        return picking ? Action::StepForward : Action::Swallow;
    if (acts)
        return isRepeat ? Action::Swallow : Action::Primary;
    return Action::Swallow;
}

std::optional<HotkeySpec> HotkeySpec::parse(const QString &spec)
{
    HotkeySpec parsed;
    const QStringList parts = spec.toLower().split(QLatin1Char('+'));
    for (const QString &raw : parts) {
        const QString part = raw.trimmed();
        // On a Mac, Qt calls ⌘ Control and the Control key Meta.
        if (part == QLatin1String("cmd") || part == QLatin1String("command"))
            parsed.modifiers |= Qt::ControlModifier;
        else if (part == QLatin1String("ctrl") || part == QLatin1String("control"))
#ifdef Q_OS_MACOS
            parsed.modifiers |= Qt::MetaModifier;
#else
            parsed.modifiers |= Qt::ControlModifier;
#endif
        else if (part == QLatin1String("alt") || part == QLatin1String("opt") || part == QLatin1String("option"))
            parsed.modifiers |= Qt::AltModifier;
        else if (part == QLatin1String("shift"))
            parsed.modifiers |= Qt::ShiftModifier;
        else if (part == QLatin1String("win"))
            parsed.modifiers |= Qt::MetaModifier;
        else if (parsed.key == 0 && part.size() == 1
                 && ((part[0] >= u'a' && part[0] <= u'z') || (part[0] >= u'0' && part[0] <= u'9')))
            parsed.key = part[0].toUpper().unicode();
        else
            return std::nullopt;
    }
    // Without a modifier the key would be taken from every other app.
    if (parsed.key == 0 || !(parsed.modifiers & ~Qt::KeyboardModifiers(Qt::ShiftModifier)))
        return std::nullopt;
    return parsed;
}

std::optional<HotkeySpec> HotkeySpec::fromKey(int key, Qt::KeyboardModifiers modifiers)
{
    modifiers = relevant(modifiers);
    const bool usable = (key >= Qt::Key_A && key <= Qt::Key_Z) || (key >= Qt::Key_0 && key <= Qt::Key_9);
    if (!usable || !(modifiers & ~Qt::KeyboardModifiers(Qt::ShiftModifier)))
        return std::nullopt;
    return HotkeySpec{modifiers, char16_t(key)};
}

QString HotkeySpec::label() const
{
    QStringList parts;
#ifdef Q_OS_MACOS
    if (modifiers & Qt::ControlModifier) parts << QStringLiteral("Cmd");
    if (modifiers & Qt::MetaModifier)    parts << QStringLiteral("Ctrl");
    if (modifiers & Qt::AltModifier)     parts << QStringLiteral("Opt");
    if (modifiers & Qt::ShiftModifier)   parts << QStringLiteral("Shift");
#else
    if (modifiers & Qt::ControlModifier) parts << QStringLiteral("Ctrl");
    if (modifiers & Qt::AltModifier)     parts << QStringLiteral("Alt");
    if (modifiers & Qt::ShiftModifier)   parts << QStringLiteral("Shift");
    if (modifiers & Qt::MetaModifier)    parts << QStringLiteral("Win");
#endif
    parts << QString(QChar(key));
    return parts.join(QLatin1Char('+'));
}
