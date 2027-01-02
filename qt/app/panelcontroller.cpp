#include "panelcontroller.h"

#include "foreground.h"
#include "kokorovoices.h"
#include "panelplacement.h"
#include "platform.h"
#include "startup.h"
#include "selectedtext.h"
#include "taskbar.h"
#include "terminalfocus.h"
#include "toast.h"

#ifndef Q_OS_WIN
#include "loginpath.h"
#endif

#include <QApplication>
#include <QClipboard>
#include <QDesktopServices>
#include <QDir>
#include <QFile>
#include <QKeyEvent>
#include <QMenu>
#include <QProcess>
#include <QScreen>
#include <QUrl>

#include <chrono>

using namespace std::chrono_literals;
using Keys::Action;
using Keys::Page;

namespace {

const QString versionKey = QStringLiteral("app/version");
const QString widgetPositionKey = QStringLiteral("widget/position");
const QString positionKey = QStringLiteral("panel/position");
// Positions and the like, which differ by computer.
#ifdef Q_OS_WIN
const QString stateFile = QStringLiteral("windows-state.ini");
#else
const QString stateFile = QStringLiteral("qt-state.ini");
#endif
constexpr int maxReminders = 3;
constexpr int gitHubSeconds = 180;
constexpr int outcomeDays[] = {1, 7, 30, 90};

// Where there's room on each screen, clear of the taskbar.
QList<QRect> freeScreens()
{
    QList<QRect> screens;
    for (const QScreen *screen : QGuiApplication::screens())
        screens.append(screen->availableGeometry());
    return screens;
}

QString statusColor(Outcomes::Status status)
{
    switch (status) {
    case Outcomes::Status::Merged:      return "#9887ef";
    case Outcomes::Status::Pushed:      return "#3987e5";
    case Outcomes::Status::Committed:   return "#00a888";
    case Outcomes::Status::NeedsReview: return "#f0994a";
    case Outcomes::Status::Clean:       break;
    }
    return {};
}

QString pullLabel(const PullRequest &pull)
{
    const QString label = pull.state == PullRequest::State::Merged ? "merged #%1"
        : pull.state == PullRequest::State::Closed ? "closed #%1" : pull.draft ? "draft #%1" : "PR #%1";
    const QString checks = pull.state != PullRequest::State::Open ? QString()
        : pull.checks == PullRequest::Checks::Passing ? QStringLiteral(" \u2713")
        : pull.checks == PullRequest::Checks::Failing ? QStringLiteral(" \u2717 checks")
        : pull.checks == PullRequest::Checks::Pending ? QStringLiteral(" \u2026") : QString();
    return label.arg(pull.number) + checks;
}

QString counted(int count, const QString &noun)
{
    return QString::number(count) + u' ' + noun + (count == 1 ? "" : "s");
}

QVariantMap hint(const QString &label, const QString &key, bool available = true)
{
#ifdef Q_OS_MACOS
    return {{"label", label}, {"key", QString(key).replace("Ctrl+", QStringLiteral("\u2318"))}, {"available", available}};
#else
    return {{"label", label}, {"key", key}, {"available", available}};
#endif
}

// Without this a Mac hides a tool window whenever another app is in front. It
// does nothing elsewhere.
void keepShown(QWindow *window)
{
    window->setProperty("_q_macAlwaysShowToolWindow", true);
}

QString capitalized(const QString &text)
{
    return text.isEmpty() ? text : text.front().toUpper() + text.mid(1);
}

}

PanelController::PanelController(QObject *parent)
    : QObject(parent), m_config(Config::load()), m_settings(m_config), m_history(stackNudgeDir() + "/events.jsonl"),
      m_sessions(stackNudgeDir() + "/sessions.json"), m_outcomes(stackNudgeDir() + "/handoffs.jsonl"),
      m_gitHub(stackNudgeDir() + "/github-feed.json"), m_slack(m_config, m_settings),
      m_phrases(stackNudgeDir() + "/phrases.user.json"),
      m_state(stackNudgeDir() + "/" + stateFile, QSettings::IniFormat)
{
    if (const QVariant saved = m_state.value(positionKey); saved.canConvert<QPoint>())
        m_position = saved.toPoint();
    m_savePosition.setSingleShot(true);
    m_savePosition.setInterval(500ms);
    connect(&m_savePosition, &QTimer::timeout, this, &PanelController::savePosition);
    connect(qApp, &QCoreApplication::aboutToQuit, this, [this] {
        if (m_savePosition.isActive())
            savePosition();
    });

    connect(&m_server, &EventServer::received, this, &PanelController::receive);
    connect(&m_server, &EventServer::hookGone, this, [this](const QUuid &id) { m_store.setBlocking(id, false); });
    connect(&m_server, &EventServer::showRequested, this, &PanelController::show);
    connect(&m_store, &EventStore::eventsChanged, this, &PanelController::updateTray);
    connect(&m_store, &EventStore::dropped, this,
            [this](const QUuid &id) { m_server.reply(id, EventServer::Reply::Release); });
    connect(&m_store, &EventStore::feedRead, &m_history, &EventLog::markRead);
    connect(&m_store, &EventStore::feedRemoved, &m_history, &EventLog::markRemoved);
    m_store.setNamer([this](const NudgeEvent &event) { return event.isFeed() ? event.chip() : m_sessions.nameFor(event); });
    if (m_settings.flag("STACKNUDGE_EVENT_HISTORY"))
        m_store.restoreFeed(m_history.records(), QDateTime::currentDateTime());
    m_store.setMaxPerSession(m_settings.choice("STACKNUDGE_EVENTS_PER_SESSION"));
    m_sessions.setStalledAfter(m_settings.choice("STACKNUDGE_STALLED_MIN"));

    for (const char *key : {"STACKNUDGE_SOUND_STOP", "STACKNUDGE_SOUND_PERMISSION"})
        m_settings.setOptions(key, Speaker::sounds());
    updateVoices();
    m_settings.setOptions("STACKNUDGE_VOICE_SPEED", {"0.6", "0.7", "0.8", "0.9", "1.0", "1.1", "1.2", "1.3", "1.4", "1.5", "1.6"});
    m_settings.setOptions("STACKNUDGE_THEME", {"blue", "cyan", "violet", "mint", "rose", "system"});
    m_settings.setOptions("STACKNUDGE_FLOATING_WIDGET", {"off", "pill"});
    m_settings.setOptions("STACKNUDGE_COMPACT_CONTENT", {"sessions", "usage"});
    m_settings.setOptions("STACKNUDGE_COMPACT_CORNER", {"tl", "tr", "bl", "br"});
    m_settings.setOptions("STACKNUDGE_COMPACT_ALPHA", {"0.4", "0.5", "0.6", "0.7", "0.8", "0.9", "1.0"});
    connect(this, &PanelController::usageChanged, this, &PanelController::widgetChanged);
    connect(this, &PanelController::muteChanged, this, &PanelController::widgetChanged);
    connect(&m_store, &EventStore::eventsChanged, this, &PanelController::widgetChanged);
    connect(&m_sessions, &SessionStore::sessionsChanged, this, &PanelController::widgetChanged);
    connect(&m_sessions, &SessionStore::namesChanged, this, &PanelController::widgetChanged);
    for (const char *key : {"hotkey", "speak-hotkey"})
        m_settings.setHidden(key, !GlobalHotkey::isAvailable());
    loadPhrases();
    connectUpdater();
    connect(&m_voices, &VoiceEngine::changed, this, [this] {
        updateVoices();
        if (!m_voices.problem().isEmpty())
            say(tr("Stackvox: %1").arg(m_voices.problem()));
    });
    // So nothing goes unsaid, one of the system's voices says it.
    connect(&m_voices, &VoiceEngine::refused, this, [this](const VoiceEngine::Line &line) {
        m_speaker.speak(line.text, m_speaker.voiceFor(KokoroVoices::phraseLanguage(line.voice)), line.speed);
    });
    connect(&m_slack, &SlackNotifier::said, this, &PanelController::say);
    connect(this, &PanelController::phrasesChanged, this, &PanelController::hintsChanged);
    connect(this, &PanelController::phraseIndexChanged, this, &PanelController::hintsChanged);

    connect(&m_scanner, &SessionScanner::scanned, this, [this](const QList<AgentSession> &found) {
        // Not under a name being typed.
        if (m_field != "rename")
            m_sessions.update(found);
        m_store.refreshAges();
        checkContexts();
    });
    connect(&m_outcomes, &OutcomeProbe::updated, this, &PanelController::updateTickets);
    // What just finished may have moved its branch on.
    connect(&m_outcomes, &OutcomeProbe::captured, this, [this] { m_lastOutcomes = {}; });
    connect(this, &PanelController::outcomesChanged, this, &PanelController::hintsChanged);
    connect(this, &PanelController::ticketIndexChanged, this, &PanelController::hintsChanged);
    updateTickets();
    connect(&m_gitHub, &GitHubWatch::updated, this, &PanelController::updatePulls);
    connect(&m_gitHub, &GitHubWatch::changed, this, [this](const QList<NudgeEvent> &events) {
        for (const NudgeEvent &event : events) {
            if (add(event))
                notify(event);
        }
    });
    connect(this, &PanelController::pullsChanged, this, &PanelController::hintsChanged);
    connect(this, &PanelController::pullIndexChanged, this, &PanelController::hintsChanged);
    connect(&m_tokens, &TokenHistory::updated, this, &PanelController::graphChanged);
    connect(this, &PanelController::graphChanged, this, &PanelController::hintsChanged);
    connect(this, &PanelController::menuChanged, this, &PanelController::hintsChanged);
    connect(&m_sessions, &SessionStore::namesChanged, &m_store, &EventStore::refreshAges);
    showPiRows();
    connect(&m_usage, &UsageProbe::updated, this, [this] {
        emit usageChanged();
        showPiRows();
        if (!m_usage.isBusy() && !m_sample)
            checkQuotas();
    });
    connect(&m_hooks, &HookInstaller::updated, this, &PanelController::updateAgents);
    connect(&m_hooks, &HookInstaller::failed, this, &PanelController::say);
    connect(&m_settings, &SettingsModel::configChanged, this, &PanelController::changeSetting);
    connect(&m_settings, &SettingsModel::triggered, this, &PanelController::triggerSetting);

    // Everything a footer hint can depend on.
    connect(&m_store, &EventStore::selectionChanged, this, &PanelController::hintsChanged);
    connect(&m_history, &EventLog::changed, this, &PanelController::hintsChanged);
    connect(&m_sessions, &SessionStore::selectionChanged, this, &PanelController::hintsChanged);
    connect(&m_settings, &SettingsModel::changed, this, &PanelController::hintsChanged);
    connect(this, &PanelController::pageChanged, this, &PanelController::hintsChanged);
    connect(this, &PanelController::muteChanged, this, &PanelController::hintsChanged);
    connect(this, &PanelController::muteChanged, this, [this] {
        m_settings.setRow("mute", isMuted() ? tr("%1 left").arg(muteLabel()) : tr("Off"));
    });

    m_mute.setSingleShot(true);
    connect(&m_mute, &QTimer::timeout, this, [this] { emit muteChanged(); updateTray(); });
    m_noticeTimer.setSingleShot(true);
    connect(&m_noticeTimer, &QTimer::timeout, this, [this] { m_notice.clear(); emit noticeChanged(); });
    connect(&m_tick, &QTimer::timeout, this, &PanelController::tick);

    connect(&m_hotkey, &GlobalHotkey::triggered, this, &PanelController::toggle);
    connect(&m_speakHotkey, &GlobalHotkey::triggered, this, &PanelController::speakSelection);
    connect(&m_store, &EventStore::eventsChanged, this, &PanelController::filterChanged);
    connect(this, &PanelController::filterChanged, this, &PanelController::filterIndexChanged);
    emit muteChanged();

    auto *menu = new QMenu;
    connect(this, &QObject::destroyed, menu, &QObject::deleteLater);
    fillTrayMenu(menu);
    m_tray.setIcon(QIcon(QStringLiteral(":/logo.png")));
    m_tray.setContextMenu(menu);
    connect(&m_tray, &QSystemTrayIcon::activated, this, [this](QSystemTrayIcon::ActivationReason reason) {
        if (reason == QSystemTrayIcon::Trigger)
            show();
    });
    connect(&m_tray, &QSystemTrayIcon::messageClicked, this, [this] {
        if (m_store.find(m_toastEvent))
            openTerminal(m_toastEvent);
        else
            show();
    });
}

void PanelController::fillTrayMenu(QMenu *menu)
{
    menu->addAction(tr("Open panel"), this, &PanelController::show);
    menu->addSeparator();
    QAction *resume = menu->addAction({}, this, &PanelController::toggleMute);
    QMenu *mute = menu->addMenu(tr("Mute notifications"));
    for (const int minutes : {15, 30, 60, 120}) {
        mute->addAction(minutes < 60 ? tr("For %1 minutes").arg(minutes) : minutes == 60 ? tr("For an hour") : tr("For 2 hours"),
                        this, [this, minutes] { muteFor(minutes); });
    }
    QHash<QString, QAction *> toggles;
    for (const auto &[key, label] : {std::pair{"STACKNUDGE_BANNER", tr("Show notifications")},
                                     std::pair{"STACKNUDGE_VOICE", tr("Say them aloud")},
                                     std::pair{"STACKNUDGE_MUTE_WHEN_FOCUSED", tr("Mute when focused")}}) {
        QAction *toggle = menu->addAction(label, this, [this, id = QString::fromLatin1(key)] {
            m_config.set(id, m_settings.flag(id) ? "false" : "true");
            changeSetting(id);
            emit m_settings.changed();
        });
        toggle->setCheckable(true);
        toggles.insert(key, toggle);
    }
    connect(menu, &QMenu::aboutToShow, this, [this, resume, mute, toggles] {
        resume->setVisible(isMuted());
        resume->setText(tr("Resume notifications (%1 left)").arg(muteLabel()));
        mute->menuAction()->setVisible(!isMuted());
        for (auto it = toggles.cbegin(); it != toggles.cend(); ++it)
            it.value()->setChecked(m_settings.flag(it.key()));
    });
    menu->addSeparator();
    menu->addAction(tr("Settings"), this, [this] {
        openPage(Page::Settings);
        show();
    });
    menu->addAction(tr("Quit StackNudge"), qApp, &QCoreApplication::quit);
}

bool PanelController::listen()
{
    if (!m_server.listen(EventServer::pipeName()))
        return false;
    setHotkey();
    setSpeakHotkey();
    m_settings.setRow("login", {}, Startup::isEnabled());
    m_hooks.refresh();
    m_slack.start();
#ifdef Q_OS_WIN
    m_tick.start(1s);
#else
    LoginPath::adopt(this, [this] { m_tick.start(1s); });
#endif
    updateTray();
    m_tray.show();
    updateWidget();
    if (m_hotkeyLabel.isEmpty() && GlobalHotkey::isAvailable())
        toast(tr("StackNudge"), tr("The panel shortcut is invalid or taken. Open the panel from this icon."));
    const QString ranLast = m_state.value(versionKey).toString();
    m_state.setValue(versionKey, Updater::currentVersion());
    if (!ranLast.isEmpty() && Update::isNewer(Updater::currentVersion(), ranLast))
        toast(tr("StackNudge"), tr("Updated to %1.").arg(Updater::currentVersion()));
    return true;
}

void PanelController::setWindow(QQuickWindow *window)
{
    m_window = window;
    keepShown(window);
    // On the window, so a key is ours before any item in it sees it.
    window->installEventFilter(this);
    connect(window, &QWindow::xChanged, this, &PanelController::windowMoved);
    connect(window, &QWindow::yChanged, this, &PanelController::windowMoved);
    connect(window, &QWindow::visibleChanged, this, &PanelController::updateWidget);
    connect(window, &QWindow::activeChanged, this, [this] {
        // A shortcut is pressed with the panel in front, and sizing or a menu
        // can take the focus for a moment.
        QTimer::singleShot(150ms, this, [this] {
            if (!m_sample && !m_recording && m_window->isVisible() && !m_window->isActive()
                && !m_settings.flag("STACKNUDGE_PANEL_PIN"))
                hide();
        });
    });
}

void PanelController::setWidget(QQuickWindow *window)
{
    m_widget = window;
    keepShown(window);
    connect(window, &QWindow::widthChanged, this, &PanelController::placeWidget);
}

bool PanelController::wantsWidget() const
{
    return !m_sample && m_settings.text("STACKNUDGE_FLOATING_WIDGET") == "pill" && !(m_window && m_window->isVisible());
}

void PanelController::updateWidget()
{
    if (!m_widget)
        return;
    m_widget->setOpacity(m_settings.text("STACKNUDGE_COMPACT_ALPHA").toDouble());
    emit widgetChanged();
    if (wantsWidget() && !m_widget->isVisible())
        placeWidget();
    m_widget->setVisible(wantsWidget());
}

void PanelController::placeWidget()
{
    using namespace PanelPlacement;
    const QRect primary = QGuiApplication::primaryScreen()->availableGeometry();
    const Corner corner = cornerFrom(m_settings.text("STACKNUDGE_COMPACT_CORNER"));
    const QVariant saved = m_state.value(widgetPositionKey);
    const QRect widget(saved.canConvert<QPoint>() ? saved.toPoint() : inCorner(corner, m_widget->size(), primary), m_widget->size());
    const QRect screen = screenOf(widget, freeScreens(), primary);
    m_widget->setPosition(m_settings.flag("STACKNUDGE_COMPACT_SNAP") ? inCorner(corner, widget.size(), screen, Taskbar::hiddenHeight())
                                                                    : inside(widget, screen));
}

void PanelController::grabWidget()
{
    m_draggingWidget = true;
    m_widgetGrip = QCursor::pos() - m_widget->position();
}

void PanelController::dragWidget()
{
    m_widget->setPosition(QCursor::pos() - m_widgetGrip);
}

void PanelController::dropWidget()
{
    using namespace PanelPlacement;
    m_draggingWidget = false;
    const QRect widget = m_widget->geometry();
    m_state.setValue(widgetPositionKey, widget.topLeft());
    if (m_settings.flag("STACKNUDGE_COMPACT_SNAP")) {
        const QRect screen = screenOf(widget, freeScreens(), QGuiApplication::primaryScreen()->availableGeometry());
        m_config.set("STACKNUDGE_COMPACT_CORNER", cornerName(nearestCorner(widget, screen)));
    }
    placeWidget();
}

QVariantMap PanelController::widget() const
{
    const QDateTime now = QDateTime::currentDateTime();
    QStringList names;
    bool busy = false;
    for (const AgentSession &session : m_sessions.sessions()) {
        if (session.isFinished())
            continue;
        names.append(m_sessions.displayName(session));
        busy = busy || session.status == "busy";
    }
    const auto waiting = std::count_if(m_store.events().cbegin(), m_store.events().cend(),
                                       [](const NudgeEvent &event) { return event.isBlocking; });
    QVariantMap shown{{"names", names}, {"busy", busy}, {"waiting", int(waiting)}, {"muted", isMuted()},
                      {"full", m_settings.text("STACKNUDGE_COMPACT_CONTENT") != "usage"},
                      {"shortUsed", 0.0}, {"longUsed", -1.0}, {"shortLabel", QStringLiteral("\u2013")}, {"longLabel", QString()},
                      {"reset", QString()}};
    for (const UsageReading &reading : m_usage.readings()) {
        const auto [first, next] = Usage::shortAndLong(reading);
        if (!first)
            continue;
        const auto percent = [this, &now](const QuotaTier &tier) {
            const double used = tier.resetsAt.isValid() && tier.resetsAt <= now ? 0 : tier.used;
            return QString::number(qRound(m_settings.flag("STACKNUDGE_QUOTA_SHOW_REMAINING") ? std::max(0.0, 100 - used) : used)) + u'%';
        };
        const auto used = [&now](const QuotaTier &tier) { return tier.resetsAt.isValid() && tier.resetsAt <= now ? 0.0 : tier.used / 100; };
        shown["shortUsed"] = used(*first);
        shown["shortLabel"] = percent(*first);
        if (next) {
            shown["longUsed"] = used(*next);
            shown["longLabel"] = Usage::shortWindow(*next) + u' ' + percent(*next);
        } else {
            shown["longLabel"] = Usage::shortWindow(*first);
        }
        // "in 2h 5m", without the clock time.
        if (first->resetsAt > now)
            shown["reset"] = first->resetLabel(now).section(QStringLiteral(" \u00B7 "), 0, 0).remove("in ");
        break;
    }
    return shown;
}

QString PanelController::muteLabel() const
{
    return isMuted() ? tr("%1m").arg((m_mute.remainingTime() + 59'999) / 60'000) : QString();
}

QString PanelController::nameOf(Page page)
{
    switch (page) {
    case Page::Events:   return "events";
    case Page::History:  return "history";
    case Page::Sessions: return "sessions";
    case Page::Usage:    return "usage";
    case Page::Outcomes: return "outcomes";
    case Page::PullRequests: return "pulls";
    case Page::Settings: return "settings";
    case Page::Phrases:  return "phrases";
    }
    return {};
}

// The strip, Ctrl+1…9 and Ctrl+← → all go by this.
QList<Page> PanelController::tabPages() const
{
    QList<Page> pages{Page::Events, Page::Sessions, Page::Usage, Page::Outcomes};
    if (m_settings.flag("STACKNUDGE_GITHUB_ACTIVITY"))
        pages.append(Page::PullRequests);
    return pages << Page::Settings;
}

QStringList PanelController::tabs() const
{
    QStringList names;
    for (const Page page : tabPages())
        names.append(page == Page::PullRequests ? tr("PRs") : capitalized(nameOf(page)));
    return names;
}

int PanelController::tab() const
{
    return int(tabPages().indexOf(m_page == Page::History ? Page::Events : m_page == Page::Phrases ? Page::Settings : m_page));
}

QVariantList PanelController::hints() const
{
    const QString enter = QStringLiteral("\u23CE");
    const QString erase = QStringLiteral("\u232B");
    const QString left = QStringLiteral("\u2190");
    const QString right = QStringLiteral("\u2192");
    if (m_recording)
        return {hint(tr("Press the new shortcut"), QStringLiteral("Ctrl+\u2026"))};
    if (m_field == "rename")
        return {hint(tr("Save"), enter)};
    if (m_field == "phrase")
        return {hint(tr("Add"), enter)};
    if (isMenuOpen())
        return {hint(tr("Choose"), QStringLiteral("\u2191\u2193")), hint(tr("Open"), enter, !(m_choices.isEmpty() && m_actions.isEmpty()))};

    switch (m_page) {
    case Page::Events: {
        const NudgeEvent *event = m_store.selected();
        const bool waiting = event && event->isBlocking;
        if (m_onChips)
            return {hint(tr("Move"), QStringLiteral("\u2190\u2192")), hint(tr("Show or hide"), "Space"),
                    hint(tr("Only this"), QStringLiteral("\u21E7\u23CE"), !m_chip.isEmpty()), hint(tr("Events"), "F")};
        if (m_confirmingClear)
            return {hint(tr("Clear %1").arg(counted(m_store.feedCount(), "feed event")), "C")};
        return {hint(waiting ? tr("Approve") : tr("Open"), enter, event),
                event && !event->members.isEmpty()
                    ? hint(m_store.isExpanded(event->id) ? tr("Collapse") : tr("Comments"), "Space")
                    : hint(tr("Terminal"), "O", event && !event->isFeed()),
                hint(waiting ? tr("Deny") : tr("Dismiss"), erase, event),
                hint(tr("Snooze"), "S", waiting),
                hint(tr("Read"), "U", event && event->isReadable()),
                hint(isMuted() ? tr("Resume") : tr("Mute"), "M"),
                hint(tr("History"), "H")};
    }
    case Page::History: {
        const EventRecord *record = m_history.selected();
        return {hint(record && !record->source.isEmpty() ? tr("Open link") : tr("Open session"), enter,
                     record && (!record->url.isEmpty() || m_sessions.sessionFor(record->toEvent()))),
                hint(tr("Search"), "/"),
                hint(tr("Events"), left, m_field.isEmpty())};
    }
    case Page::Sessions: {
        const AgentSession *session = m_sessions.selected();
        const bool running = session && !session->isFinished();
        return {hint(tr("Open"), enter, running), hint(tr("Rename"), "N", session),
                hint(session && m_sessions.isMuted(*session) ? tr("Unmute") : tr("Mute"), "M", session),
                hint(tr("End"), "Ctrl+" + erase, running),
                hint(tr("Resume"), "O"), hint(tr("New"), "T")};
    }
    case Page::Usage:
        if (onGraph()) {
            const QStringList agents = graphAgents();
            return {hint(tr("Measure"), QStringLiteral("\u2191\u2193")), hint(tr("Hours"), "W"),
                    hint(tr("Refresh"), "R", !m_tokens.isBusy()),
                    hint(m_usagePane == 1 ? tr("Limits") : Usage::agentName(agents[m_usagePane - 2]), left),
                    hint(m_usagePane < agents.size() ? Usage::agentName(agents[m_usagePane]) : tr("Next"), right,
                         m_usagePane < agents.size())};
        }
        return {hint(tr("Scroll"), QStringLiteral("\u2191\u2193")), hint(tr("Refresh"), "R", !m_usage.isBusy()),
                hint(m_settings.flag("STACKNUDGE_QUOTA_TRACKING") ? tr("Pause") : tr("Track"), "P"),
                hint(tr("History"), right)};
    case Page::Outcomes: {
        if (!m_onTickets)
            return {hint(tr("Scroll"), QStringLiteral("\u2191\u2193")), hint(tr("Window"), "W"), hint(tr("Tickets"), right)};
        const bool linked = m_ticketIndex < m_tickets.size() && !m_tickets[m_ticketIndex].url.isEmpty();
        return {hint(tr("Open"), enter, linked), hint(tr("Remove"), erase, !m_tickets.isEmpty()),
                hint(tr("Overview"), left)};
    }
    case Page::PullRequests:
        return {hint(tr("Choose"), QStringLiteral("\u2191\u2193"), !m_pulls.isEmpty()),
                hint(tr("Open"), enter, !m_pulls.isEmpty())};
    case Page::Phrases: {
        const PhraseBook::Entry entry = m_phrases.entries().value(m_phraseIndex);
        return {hint(tr("Turn on or off"), "Space", !entry.phrase.isEmpty() && !entry.isOwn),
                hint(tr("Remove"), "Ctrl+" + erase, entry.isOwn), hint(tr("Add"), "/"), hint(tr("Settings"), left)};
    }
    case Page::Settings:
        if (!m_settings.inRows())
            return {hint(tr("Open"), enter)};
        if (m_settings.isPicking())
            return {hint(tr("Change"), left + right), hint(tr("Done"), enter)};
        return {hint(tr("Change"), enter, m_settings.row() < m_settings.currentRows().size()),
                hint(tr("Categories"), left)};
    }
    return {};
}

void PanelController::openTab(int index)
{
    const QList<Page> pages = tabPages();
    if (index >= 0 && index < pages.size())
        openPage(pages[index]);
}

void PanelController::openPage(Page page)
{
    if (canCancel())
        cancelField();
    if (page == Page::Usage && m_page != page && std::exchange(m_usagePane, 0) != 0)
        emit graphChanged();
    if (page == Page::Outcomes && m_page != page && std::exchange(m_onTickets, false))
        emit outcomesChanged();
    if (page == Page::Settings && m_page != page && m_page != Page::Phrases)
        m_settings.leave();
    if (m_page == Page::History && page != m_page) {
        m_history.setQuery({});
        setFieldText({});
    }
    m_page = page;
    m_confirmingClear = false;
    if (std::exchange(m_onChips, false))
        emit filterIndexChanged();
    emit pageChanged();
    // You may have signed in since it last found nothing.
    if (page == Page::PullRequests && !m_gitHub.snapshot())
        m_lastGitHub = {};
    // What the page shows may be from a while ago.
    m_lastScan = {};
    if (page == Page::Settings && !m_sample)
        m_hooks.refresh();
    tick();
}

// A click only ever goes to the agent: approving takes a deliberate key press.
void PanelController::clickRow(int row)
{
    if (m_page == Page::Events) {
        m_store.setSelectedIndex(row);
        if (const NudgeEvent *event = m_store.selected())
            openTerminal(event->id);
    } else if (m_page == Page::History) {
        m_history.setSelectedIndex(row);
    } else if (m_page == Page::Sessions) {
        m_sessions.setSelectedIndex(row);
    } else if (m_page == Page::Outcomes) {
        m_ticketIndex = row;
        emit ticketIndexChanged();
        performOnOutcomes(Action::Primary);
    } else if (m_page == Page::Phrases) {
        m_phraseIndex = row;
        emit phraseIndexChanged();
    } else if (m_page == Page::PullRequests) {
        m_pullIndex = row;
        emit pullIndexChanged();
        perform(Action::Primary);
    } else if (m_page == Page::Settings) {
        // A second click on a value moves it on, since there's nothing to drag.
        const bool same = m_settings.inRows() && m_settings.row() == row && m_settings.isPicking();
        if (!m_settings.inRows())
            m_settings.enter();
        if (m_settings.row() != row)
            m_settings.selectRow(row);
        if (same)
            m_settings.step(1);
        else
            m_settings.activate();
    }
}

void PanelController::clickCategory(int index)
{
    m_settings.leave();
    m_settings.setCategory(index);
}

void PanelController::show()
{
    if (!m_window)
        return;
    if (!m_window->isVisible())
        placeWindow();
    m_store.refreshAges();
    m_lastScan = {};
    Foreground::take();
    m_window->show();
    m_window->raise();
    m_window->requestActivate();
    tick();
}

void PanelController::placeWindow()
{
    const QScreen *current = QGuiApplication::screenAt(QCursor::pos());
    if (!current)
        current = QGuiApplication::primaryScreen();
    m_window->setPosition(
        PanelPlacement::position(m_position, m_window->size(), freeScreens(), current->availableGeometry()));
}

// Our own placement happens while hidden, so a move while visible is the user's.
void PanelController::windowMoved()
{
    if (!m_window->isVisible())
        return;
    m_position = m_window->position();
    m_savePosition.start();
}

void PanelController::savePosition()
{
    m_savePosition.stop();
    m_state.setValue(positionKey, *m_position);
    m_state.sync();
}

void PanelController::toggle()
{
    if (m_window && m_window->isVisible() && m_window->isActive())
        hide();
    else
        show();
}

void PanelController::hide()
{
    if (canCancel())
        cancelField();
    const bool confirming = std::exchange(m_confirmingClear, false);
    const bool onChips = std::exchange(m_onChips, false);
    if (confirming || onChips)
        emit hintsChanged();
    if (onChips)
        emit filterIndexChanged();
    if (m_window)
        m_window->hide();
    Foreground::giveBack();
}

bool PanelController::eventFilter(QObject *watched, QEvent *event)
{
    if (watched == m_window && event->type() == QEvent::KeyPress && handleKey(*static_cast<QKeyEvent *>(event)))
        return true;
    if (watched == m_window && event->type() == QEvent::KeyRelease && !static_cast<QKeyEvent *>(event)->isAutoRepeat())
        m_ignoreRepeatsOf = 0;
    return QObject::eventFilter(watched, event);
}

bool PanelController::handleKey(const QKeyEvent &key)
{
    if (key.isAutoRepeat() && key.key() == m_ignoreRepeatsOf)
        return true;
    m_ignoreRepeatsOf = 0;

    const Keys::Focus focus{!m_field.isEmpty(), m_fieldText.isEmpty(), m_recording, isMenuOpen()};
    if (const auto action = Keys::global(key.key(), key.modifiers(), focus)) {
        if (*action == Action::CancelField)
            m_ignoreRepeatsOf = key.key();
        perform(*action);
        return true;
    }
    if (m_recording) {
        recordHotkey(key);
        return true;
    }
    if (!m_field.isEmpty()) {
        const bool enter = key.key() == Qt::Key_Return || key.key() == Qt::Key_Enter;
        if (enter && !key.isAutoRepeat()) {
            m_ignoreRepeatsOf = key.key();
            commitField();
        }
        // The list under a filter still moves.
        if (m_field == "filter" && (key.key() == Qt::Key_Up || key.key() == Qt::Key_Down)) {
            if (const auto action = Keys::history(key.key(), key.modifiers(), key.isAutoRepeat(), {}))
                perform(*action);
            return true;
        }
        return enter;
    }
    if (isMenuOpen() && Keys::tabNumber(key.key(), key.modifiers()) < 0) {
        perform(Keys::menu(key.key(), key.modifiers(), key.isAutoRepeat()));
        return true;
    }
    if (const int tab = Keys::tabNumber(key.key(), key.modifiers()); tab >= 0) {
        openTab(tab);
        return true;
    }

    // Any other key backs out, and does nothing else: a stray Backspace mustn't
    // also deny a prompt.
    if (m_confirmingClear) {
        if (key.isAutoRepeat())
            return true;
        m_confirmingClear = false;
        if (key.key() == Qt::Key_C && key.modifiers() == Qt::NoModifier)
            m_store.clearFeed();
        emit hintsChanged();
        return true;
    }

    std::optional<Action> action;
    switch (m_page) {
    case Page::Events:
        action = m_onChips ? Keys::chips(key.key(), key.modifiers(), key.isAutoRepeat())
            : Keys::events(key.key(), key.modifiers(), key.isAutoRepeat()); break;
    case Page::History:  action = Keys::history(key.key(), key.modifiers(), key.isAutoRepeat(), key.text()); break;
    case Page::Sessions: action = Keys::sessions(key.key(), key.modifiers(), key.isAutoRepeat()); break;
    case Page::Usage:    action = Keys::usage(key.key(), key.modifiers(), key.isAutoRepeat(), onGraph()); break;
    case Page::Outcomes: action = Keys::outcomes(key.key(), key.modifiers(), key.isAutoRepeat(), m_onTickets); break;
    case Page::Phrases:  action = Keys::phrases(key.key(), key.modifiers(), key.isAutoRepeat()); break;
    case Page::PullRequests: action = Keys::pullRequests(key.key(), key.modifiers(), key.isAutoRepeat()); break;
    case Page::Settings:
        action = Keys::settings(key.key(), key.modifiers(), key.isAutoRepeat(), m_settings.inRows(), m_settings.isPicking());
        break;
    }
    if (!action)
        return false;
    if (*action == Action::TypeInFilter)
        openField("filter", m_fieldText + key.text());
    else
        perform(*action);
    return true;
}

void PanelController::perform(Action action)
{
    switch (action) {
    case Action::Hide:         hide(); return;
    case Action::CancelField:  cancelField(); return;
    case Action::PreviousTab:  openTab(tab() - 1); return;
    case Action::NextTab:      openTab(tab() + 1); return;
    case Action::OpenSettings: openPage(Page::Settings); return;
    case Action::MoveUp:
    case Action::MoveDown:
    case Action::JumpFirst:
    case Action::JumpLast:     move(action); return;
    default: break;
    }
    if (isMenuOpen()) {
        if (action == Action::Primary)
            chooseFromMenu();
        return;
    }
    switch (m_page) {
    case Page::Events:
        if (m_onChips || action == Action::FocusChips)
            performOnChips(action);
        else
            performOnEvents(action);
        break;
    case Page::Sessions: performOnSessions(action); break;
    case Page::Settings: performOnSettings(action); break;
    case Page::Usage:    performOnUsage(action); break;
    case Page::Outcomes: performOnOutcomes(action); break;
    case Page::Phrases:  performOnPhrases(action); break;
    case Page::PullRequests:
        if (action == Action::Primary && m_pullIndex < m_pulls.size())
            openLink(m_pulls[m_pullIndex].url);
        break;
    case Page::History:
        if (action == Action::Back) {
            openPage(Page::Events);
        } else if (action == Action::FocusFilter) {
            openField("filter", m_fieldText);
        } else if (action == Action::Primary && m_history.selected()) {
            if (const QString url = m_history.selected()->toEvent().url; !url.isEmpty()) {
                openLink(url);
                break;
            }
            if (const AgentSession *session = m_sessions.sessionFor(m_history.selected()->toEvent()))
                openSession(*session);
        }
        break;
    }
}

void PanelController::move(Action action)
{
    const bool jump = action == Action::JumpFirst || action == Action::JumpLast;
    const int direction = action == Action::MoveUp || action == Action::JumpFirst ? -1 : 1;
    // Selections clamp, so a jump is a very long step.
    const int delta = jump ? direction * 1'000'000 : direction;
    if (isMenuOpen()) {
        m_menuIndex = std::clamp(m_menuIndex + delta, 0, std::max(0, int(m_choices.size() + m_actions.size()) - 1));
        emit menuIndexChanged();
        return;
    }
    switch (m_page) {
    case Page::Events:   m_store.moveSelection(delta); break;
    case Page::History:  m_history.moveSelection(delta); break;
    case Page::Sessions: m_sessions.moveSelection(delta); break;
    case Page::Usage:
        if (onGraph()) {
            m_metric = std::clamp(m_metric + delta, 0, UsageHistory::metricCount - 1);
            emit graphChanged();
        } else {
            emit scrollPage(direction, jump ? direction : 0);
        }
        break;
    case Page::Outcomes:
        if (m_onTickets) {
            m_ticketIndex = std::clamp(m_ticketIndex + delta, 0, std::max(0, int(m_tickets.size()) - 1));
            emit ticketIndexChanged();
        } else {
            emit scrollPage(direction, jump ? direction : 0);
        }
        break;
    case Page::Phrases:
        m_phraseIndex = std::clamp(m_phraseIndex + delta, 0, std::max(0, int(m_phrases.entries().size()) - 1));
        emit phraseIndexChanged();
        break;
    case Page::PullRequests:
        m_pullIndex = std::clamp(m_pullIndex + delta, 0, std::max(0, int(m_pulls.size()) - 1));
        emit pullIndexChanged();
        break;
    case Page::Settings:
        // Jumping changes category from either side, as on the Mac.
        if (!m_settings.inRows() || jump)
            m_settings.moveCategory(m_settings.inRows() ? direction : delta);
        else
            m_settings.moveRow(delta);
        break;
    }
}

void PanelController::performOnEvents(Action action)
{
    const NudgeEvent *event = m_store.selected();
    switch (action) {
    case Action::Primary:
        if (event && event->isBlocking)
            answer(EventServer::Reply::Allow);
        else if (event)
            openTerminal(event->id);
        break;
    case Action::OpenTerminal:
        if (event)
            openTerminal(event->id);
        break;
    // On an event nothing waits for, the reply goes nowhere and it's a dismissal.
    case Action::Dismiss:     answer(EventServer::Reply::Deny); break;
    case Action::Snooze5:     snooze(5); break;
    case Action::Snooze15:    snooze(15); break;
    case Action::Mute:        toggleMute(); break;
    case Action::ToggleRead:
        if (event)
            m_store.toggleRead(event->id);
        break;
    case Action::MarkAllRead: m_store.markAllRead(); break;
    case Action::History:     openPage(Page::History); break;
    case Action::ToggleExpanded:
    case Action::Expand:
    case Action::Collapse:
        if (event)
            m_store.setExpanded(event->id, action == Action::Expand
                                || (action == Action::ToggleExpanded && !m_store.isExpanded(event->id)));
        break;
    case Action::ClearFeed:
        m_confirmingClear = m_store.feedCount() > 0;
        emit hintsChanged();
        break;
    default: break;
    }
}

QStringList PanelController::filterKeys() const
{
    return EventFilter::keysIn(m_store.events());
}

// One kind of event leaves nothing to choose between, unless it's hidden.
QVariantList PanelController::filterChips() const
{
    const QStringList keys = filterKeys();
    const EventFilter &filter = m_store.filter();
    if (keys.isEmpty() || (keys.size() == 1 && filter.showsAll(keys)))
        return {};
    QVariantList chips{QVariantMap{{"label", filter.showsAll(keys) ? tr("None") : tr("All")}, {"on", false}, {"unread", 0}}};
    for (const QString &key : keys) {
        const auto unread = std::count_if(m_store.events().cbegin(), m_store.events().cend(), [&key](const NudgeEvent &event) {
            return event.isPending() && EventFilter::keyOf(event) == key;
        });
        chips.append(QVariantMap{{"label", EventFilter::labelOf(key)}, {"on", filter.shows(key)}, {"unread", int(unread)}});
    }
    return chips;
}

int PanelController::filterIndex() const
{
    return m_onChips ? int(filterKeys().indexOf(m_chip)) + 1 : -1;
}

void PanelController::applyChip(const QString &key, bool only)
{
    EventFilter filter = m_store.filter();
    if (key.isEmpty())
        filter.toggleAll(filterKeys());
    else if (only)
        filter.showOnly(key, filterKeys());
    else
        filter.toggle(key);
    m_store.setFilter(filter);
}

void PanelController::clickChip(int index, bool only)
{
    applyChip(filterKeys().value(index - 1), only);
}

void PanelController::performOnChips(Action action)
{
    if (filterChips().isEmpty()) {
        m_onChips = false;
        emit filterIndexChanged();
        emit hintsChanged();
        return;
    }
    // The chip it was on may have gone with its last event.
    const QStringList chips = QStringList{QString()} + filterKeys();
    const int at = std::max(0, int(chips.indexOf(m_chip)));
    switch (action) {
    case Action::FocusChips:   m_onChips = true; break;
    case Action::LeaveChips:   m_onChips = false; break;
    case Action::PreviousChip: m_chip = chips[std::max(0, at - 1)]; break;
    case Action::NextChip:     m_chip = chips[std::min(at + 1, int(chips.size()) - 1)]; break;
    case Action::ToggleChip:   applyChip(chips[at], false); break;
    case Action::OnlyChip:     applyChip(chips[at], true); break;
    default: break;
    }
    if (filterChips().isEmpty())
        m_onChips = false;
    emit filterIndexChanged();
    emit hintsChanged();
}

QColor PanelController::accent() const
{
    static const QHash<QString, QColor> colors{{"cyan", "#66d9ff"}, {"violet", "#b88cff"}, {"mint", "#80f2c7"}, {"rose", "#ff8cc7"}};
    const QString name = m_settings.text("STACKNUDGE_THEME");
    if (name == "system")
        return QGuiApplication::palette().color(QPalette::Accent);
    return colors.value(name, "#3b82e0");
}

void PanelController::performOnSessions(Action action)
{
    if (action == Action::Resume)
        offerRecent();
    if (action == Action::NewSession)
        offerFolders();
    if (!m_sessions.selected())
        return;
    const AgentSession session = *m_sessions.selected();
    switch (action) {
    case Action::Primary:
        if (!session.isFinished())
            openSession(session);
        break;
    case Action::Mute:
        m_sessions.toggleMuted(session);
        break;
    case Action::Rename:
        m_renaming = session;
        openField("rename", m_sessions.displayName(session));
        break;
    case Action::Kill:
        if (!session.isFinished()) {
            m_scanner.stop(session);
            say(tr("Asked %1 to end.").arg(m_sessions.displayName(session)));
            QTimer::singleShot(1s, &m_scanner, &SessionScanner::scan);
        }
        break;
    default: break;
    }
}

void PanelController::performOnOutcomes(Action action)
{
    switch (action) {
    case Action::CycleWindow: m_outcomeWindow = (m_outcomeWindow + 1) % int(std::size(outcomeDays)); break;
    case Action::Enter:       m_onTickets = true; break;
    case Action::Back:        m_onTickets = false; break;
    case Action::Primary:
        if (m_ticketIndex < m_tickets.size() && !m_tickets[m_ticketIndex].url.isEmpty()) {
            openLink(m_tickets[m_ticketIndex].url);
        }
        return;
    case Action::Dismiss:
        if (m_ticketIndex < m_tickets.size()) {
            m_outcomes.ledger().remove(m_tickets[m_ticketIndex].branches);
            updateTickets();
        }
        return;
    default: return;
    }
    emit outcomesChanged();
}

// Each language has its own, so they follow the voice.
void PanelController::loadPhrases()
{
    const QString voice = m_settings.text("STACKNUDGE_VOICE_NAME");
    const QString language = KokoroVoices::contains(voice) ? KokoroVoices::phraseLanguage(voice) : m_speaker.languageOf(voice);
    QFile file(":/phrases/" + language + ".sh");
    m_phrases.load(language, file.open(QIODevice::ReadOnly) ? QString::fromUtf8(file.readAll()) : QString());
    m_phraseIndex = 0;
    emit phrasesChanged();
    emit phraseIndexChanged();
}

// A new phrase joins the ones the keyboard is among.
bool PanelController::addsToPrompts() const
{
    return m_phrases.entries().value(m_phraseIndex).permission;
}

QString PanelController::phraseHelp() const
{
    return addsToPrompts() ? tr("Press / to add one for when an agent needs approval. %s is the project's name.")
                           : tr("Press / to add one for when an agent is done. %s is the project's name.");
}

QVariantList PanelController::phrases() const
{
    QVariantList shown;
    const QList<PhraseBook::Entry> &entries = m_phrases.entries();
    for (qsizetype i = 0; i < entries.size(); ++i) {
        const bool first = i == 0 || entries[i - 1].permission != entries[i].permission;
        shown.append(QVariantMap{{"phrase", entries[i].phrase}, {"own", entries[i].isOwn}, {"off", entries[i].isOff},
                                 {"heading", !first ? QString() : entries[i].permission ? tr("When an agent needs approval")
                                                                                        : tr("When an agent is done")}});
    }
    return shown;
}

void PanelController::performOnPhrases(Action action)
{
    switch (action) {
    case Action::Back:         openPage(Page::Settings); return;
    case Action::AddPhrase:    openField("phrase", {}); return;
    case Action::TogglePhrase: m_phrases.toggle(m_phraseIndex); break;
    case Action::RemovePhrase: m_phrases.remove(m_phraseIndex); break;
    default: return;
    }
    m_phraseIndex = std::clamp(m_phraseIndex, 0, std::max(0, int(m_phrases.entries().size()) - 1));
    emit phrasesChanged();
    emit phraseIndexChanged();
}

void PanelController::openLink(const QString &url)
{
    QDesktopServices::openUrl(QUrl(url));
    hide();
}

// Keeps the keyboard on the pull request it was on, wherever it has moved to.
void PanelController::updatePulls()
{
    const QString current = m_pulls.value(m_pullIndex).url;
    m_pulls = m_gitHub.snapshot() ? GitHubFeed::rows(*m_gitHub.snapshot(), m_settings.flag("STACKNUDGE_GITHUB_TEAM_REVIEWS"),
                                                     QDateTime::currentDateTime())
                                  : QList<GitHubFeed::Row>();
    const auto found = std::find_if(m_pulls.cbegin(), m_pulls.cend(),
                                    [&current](const GitHubFeed::Row &row) { return row.url == current; });
    m_pullIndex = found != m_pulls.cend() ? int(found - m_pulls.cbegin())
                                          : std::clamp(m_pullIndex, 0, std::max(0, int(m_pulls.size()) - 1));
    emit pullsChanged();
    emit pullIndexChanged();
}

QVariantList PanelController::pullRequests() const
{
    QVariantList shown;
    for (qsizetype i = 0; i < m_pulls.size(); ++i) {
        const GitHubFeed::Row &row = m_pulls[i];
        QString heading;
        if (i == 0 || m_pulls[i - 1].review != row.review) {
            const auto count = std::count_if(m_pulls.cbegin(), m_pulls.cend(),
                                             [&row](const GitHubFeed::Row &other) { return other.review == row.review; });
            heading = (row.review ? tr("To review") : tr("Mine")) + QStringLiteral(" \u00B7 %1").arg(count);
        }
        QVariantList chips;
        for (const GitHubFeed::Chip &chip : row.chips)
            chips.append(QVariantMap{{"text", chip.text}, {"tone", chip.tone}});
        shown.append(QVariantMap{{"title", row.title}, {"label", row.label}, {"heading", heading}, {"chips", chips}});
    }
    return shown;
}

QString PanelController::pullNote() const
{
    if (m_gitHub.snapshot())
        return m_settings.flag("STACKNUDGE_GITHUB_TEAM_REVIEWS")
            ? tr("Nothing open: no pull requests of yours, and no reviews waiting on you.")
            : tr("Nothing open: no pull requests of yours, and no reviews asked of you by name. Settings, GitHub can show your teams' too.");
    return m_gitHub.hasAnswered()
        ? tr("Couldn't get your pull requests. StackNudge reads them with GitHub's gh tool: install it%1 and run gh auth login.")
              .arg(Platform::hasWsl ? tr(" in Windows or WSL") : QString())
        : tr("Loading your pull requests\u2026");
}

void PanelController::updateTickets()
{
    const Outcomes::State &state = m_outcomes.state();
    const bool hideShipped = m_settings.flag("STACKNUDGE_HIDE_SHIPPED");
    const QString link = m_config.text("STACKNUDGE_TICKET_URL");
    const QString dot = QStringLiteral(" \u00B7 ");
    m_tickets.clear();
    m_ticketsHidden = false;
    for (const Outcomes::Group &group : Outcomes::groups(m_outcomes.ledger().all())) {
        if (hideShipped && group.isShipped(state)) {
            m_ticketsHidden = true;
            continue;
        }
        TicketRow header;
        QList<TicketRow> rows;
        int files = 0, insertions = 0, deletions = 0;
        std::optional<Outcomes::Status> furthest;
        for (const Outcomes::Branch &branch : group.branches) {
            const auto status = state.of(branch.key);
            const PullRequest pull = state.pulls.value(branch.key);
            header.branches.append(branch.key);
            if (header.url.isEmpty())
                header.url = pull.url;
            if (status && (!furthest || *status > *furthest))
                furthest = status;
            files += branch.files;
            insertions += branch.insertions;
            deletions += branch.deletions;
            QStringList detail{counted(branch.sessions, "session")};
            if (branch.tokens > 0)
                detail.append(UsageHistory::countLabel(branch.tokens));
            if (branch.files > 0)
                detail.append(counted(branch.files, "file"));
            rows.append({{branch.key}, {}, pull.url, QVariantMap{
                {"branch", true}, {"label", branch.name}, {"detail", detail.join(dot)},
                {"status", pull.number ? pullLabel(pull) : status && *status != Outcomes::Status::Clean
                               ? Outcomes::statusLabel(*status) : QString()},
                {"color", status ? statusColor(*status) : QString()}}});
        }
        QStringList detail{counted(group.sessions, "session")};
        if (group.tokens > 0)
            detail.append(tr("%1 tokens").arg(UsageHistory::countLabel(group.tokens)));
        if (files > 0)
            detail.append(counted(files, "file") + QStringLiteral(" +%1 \u2212%2").arg(insertions).arg(deletions));
        detail.append(group.agents.join(", "));
        if (group.isTicket)
            detail.append(group.repos.join(", "));
        if (group.isTicket && link.contains("{key}"))
            header.url = QString(link).replace("{key}", group.label);
        header.shown = {{"branch", false}, {"label", group.label}, {"detail", detail.join(dot)},
                        {"status", furthest && *furthest != Outcomes::Status::Clean ? Outcomes::statusLabel(*furthest) : QString()},
                        {"color", furthest ? statusColor(*furthest) : QString()}};
        m_tickets.append(header);
        m_tickets += rows;
    }
    m_ticketIndex = std::clamp(m_ticketIndex, 0, std::max(0, int(m_tickets.size()) - 1));
    emit outcomesChanged();
    emit ticketIndexChanged();
}

QVariantList PanelController::tickets() const
{
    QVariantList rows;
    for (const TicketRow &row : m_tickets)
        rows.append(row.shown);
    return rows;
}

QVariantMap PanelController::outcomes() const
{
    const int days = outcomeDays[m_outcomeWindow];
    const Outcomes::Summary summary =
        Outcomes::summarize(m_outcomes.ledger().all(), m_outcomes.state(), days, QDateTime::currentDateTime());
    const auto percent = [](qint64 part, qint64 whole) {
        return QString::number(whole > 0 ? qRound(100.0 * part / whole) : 0) + u'%';
    };
    static const char *const names[] = {"shipped", "in flight", "abandoned"};
    QVariantList buckets;
    for (int i = 0; i < 3; ++i) {
        if (const qint64 tokens = summary.byBucket[i])
            buckets.append(QVariantMap{{"kind", i}, {"label", names[i]}, {"part", double(tokens) / summary.tokens},
                                       {"value", UsageHistory::countLabel(tokens) + QStringLiteral(" \u00B7 ") + percent(tokens, summary.tokens)}});
    }
    const auto row = [](const QString &label, const QString &note, qint64 tokens, int kind = -1) {
        return QVariantMap{{"label", label}, {"note", note}, {"value", UsageHistory::countLabel(tokens)}, {"kind", kind}};
    };
    QVariantList top, agents, models;
    for (const Outcomes::Top &ticket : summary.top)
        top.append(row(ticket.label, ticket.status && *ticket.status != Outcomes::Status::Clean
                           ? Outcomes::statusLabel(*ticket.status) : QString(), ticket.tokens, int(ticket.bucket)));
    for (const Outcomes::Share &agent : summary.agents)
        agents.append(row(agent.label, tr("%1 shipped").arg(percent(agent.shipped, agent.tokens)), agent.tokens));
    for (const Outcomes::Share &model : summary.models)
        models.append(row(model.label, {}, model.tokens));
    QVariantList sections{QVariantMap{{"title", tr("Most tokens")}, {"rows", top}},
                          QVariantMap{{"title", tr("Agents")}, {"rows", agents}}};
    if (!models.isEmpty())
        sections.append(QVariantMap{{"title", tr("Models")}, {"rows", models}});
    const QString window = days == 1 ? tr("Last 24 hours") : tr("Last %1 days").arg(days);
    return {{"sessions", summary.sessions}, {"shipped", percent(summary.byBucket[0], summary.tokens)},
            {"total", tr("%1 tokens \u00B7 %2 \u00B7 %3").arg(UsageHistory::countLabel(summary.tokens),
                          counted(summary.sessions, "session"), counted(summary.tickets, "ticket"))},
            {"window", window}, {"buckets", buckets}, {"sections", sections}, {"hidden", m_ticketsHidden},
            {"note", tr("%1: nothing yet. When an agent finishes a turn in a git repo, what it spent and whether it shipped shows here.").arg(window)}};
}

// There's a graph for each agent that has a limit or has done anything today.
QStringList PanelController::graphAgents() const
{
    QStringList agents;
    for (const QString &agent : {QStringLiteral("claude"), QStringLiteral("codex"), QStringLiteral("pi")}) {
        bool known = !m_tokens.turns(agent).isEmpty();
        for (const UsageReading &reading : m_usage.readings())
            known = known || reading.agent == agent;
        if (known)
            agents.append(agent);
    }
    return agents.isEmpty() ? QStringList{"claude"} : agents;
}

void PanelController::performOnUsage(Action action)
{
    const int pane = m_usagePane;
    switch (action) {
    case Action::StepForward: m_usagePane = std::min(m_usagePane + 1, int(graphAgents().size())); break;
    case Action::StepBack:    m_usagePane = std::max(0, m_usagePane - 1); break;
    case Action::TogglePolling:
        m_config.set("STACKNUDGE_QUOTA_TRACKING", m_settings.flag("STACKNUDGE_QUOTA_TRACKING") ? "false" : "true");
        m_lastUsage = {};
        emit usageChanged();
        emit hintsChanged();
        break;
    case Action::CycleWindow: m_graphWindow = (m_graphWindow + 1) % int(std::size(UsageHistory::windows)); break;
    case Action::Refresh:
        if (onGraph()) {
            m_lastTokens = {};
        } else {
            m_lastUsage = QDateTime::currentDateTime();
            refreshUsage();
        }
        break;
    default: return;
    }
    emit graphChanged();
    if (onGraph() && (pane == 0 || action == Action::Refresh))
        tick();
}

QVariantMap PanelController::graph() const
{
    const QString agent = graphAgents().value(std::max(0, m_usagePane - 1), "claude");
    const auto metric = UsageHistory::Metric(m_metric);
    const int hours = UsageHistory::windows[m_graphWindow];
    const QDateTime now = QDateTime::currentDateTime();
    const QList<UsageHistory::Bar> bars = UsageHistory::bars(m_tokens.turns(agent), metric, hours, now);
    const qint64 seconds = hours * 3600 / UsageHistory::barCount;
    qint64 total = 0;
    qint64 peak = 0;
    QVariantList shown;
    for (const UsageHistory::Bar &bar : bars) {
        total += bar.value;
        peak = std::max(peak, bar.value);
        shown.append(QVariantMap{{"value", bar.value},
                                 {"label", QStringLiteral("%1\u2013%2 \u00B7 %3").arg(bar.start.toString("HH:mm"),
                                      bar.start.addSecs(seconds).toString("HH:mm"), UsageHistory::countLabel(bar.value))}});
    }
    // Round hours, about six of them.
    QVariantList ticks;
    const qint64 first = bars.first().start.toSecsSinceEpoch();
    const int every = hours / 6;
    QDateTime tick(bars.first().start.date(), QTime(bars.first().start.time().hour(), 0));
    for (; tick < now; tick = tick.addSecs(3600)) {
        const double at = double(tick.toSecsSinceEpoch() - first) / (hours * 3600);
        if (tick.time().hour() % every == 0 && at >= 0.02)
            ticks.append(QVariantMap{{"label", tick.toString("HH:mm")}, {"at", at}});
    }
    return {{"title", Usage::agentName(agent)}, {"metric", UsageHistory::metricLabel(metric)}, {"hours", hours},
            {"total", UsageHistory::countLabel(total)}, {"peak", peak},
            {"peakLabel", tr("%1 in %2 min").arg(UsageHistory::countLabel(peak)).arg(seconds / 60)},
            {"bars", shown}, {"ticks", ticks},
            {"note", m_tokens.hasAnswered() ? tr("Nothing in the last %1 hours").arg(hours) : tr("Reading transcripts\u2026")}};
}

void PanelController::showMenu(const QString &title, const QList<RecentSession> &choices, const QString &note)
{
    m_menuTitle = title;
    m_actions.clear();
    m_choices = choices;
    m_menuNote = note;
    m_menuIndex = 0;
    emit menuChanged();
    emit menuIndexChanged();
}

void PanelController::closeMenu()
{
    ++m_menuRequest;
    showMenu({}, {}, {});
}

QVariantList PanelController::menuItems() const
{
    const QDateTime now = QDateTime::currentDateTime();
    QVariantList items;
    for (const MenuAction &action : m_actions)
        items.append(QVariantMap{{"label", action.label}, {"detail", action.detail}, {"note", QString()}});
    for (const RecentSession &choice : m_choices) {
        items.append(QVariantMap{{"label", NudgeEvent::projectName(choice.folder)},
                                 {"detail", choice.title.isEmpty() ? choice.folder : choice.title},
                                 {"note", choice.at.isValid() ? EventStore::ageLabel(choice.at, now)
                                          : choice.distro.isEmpty() ? Platform::thisComputer() : choice.distro}});
    }
    return items;
}

void PanelController::offerRecent()
{
    const QString title = tr("Resume a session");
    const int request = ++m_menuRequest;
    showMenu(title, {}, tr("Looking\u2026"));
    m_launcher.findRecent([this, request, title](const QList<RecentSession> &found) {
        if (request != m_menuRequest)
            return;
        QStringList running;
        for (const AgentSession &session : m_sessions.sessions()) {
            if (!session.isFinished())
                running.append(session.sessionId);
        }
        showMenu(title, SessionLaunch::offer(found, running, 15), tr("No sessions to resume"));
    });
}

void PanelController::offerFolders()
{
    const QString title = tr("Start Claude Code in");
    const int request = ++m_menuRequest;
    showMenu(title, {}, tr("Looking\u2026"));
    const QString root = m_config.text("STACKNUDGE_CHECKOUTS_ROOT");
    if (!root.isEmpty()) {
        m_launcher.findRepos(root, [this, request, title, root](const QList<RecentSession> &found) {
            if (request == m_menuRequest)
                showMenu(title, found, tr("No git checkouts in %1").arg(root));
        });
        return;
    }
    // Without a folder of checkouts, wherever you've worked lately.
    m_launcher.findRecent([this, request, title](const QList<RecentSession> &found) {
        if (request != m_menuRequest)
            return;
        QList<RecentSession> folders;
        for (const RecentSession &session : SessionLaunch::offer(found, {}, 80)) {
            const bool known = std::any_of(folders.cbegin(), folders.cend(), [&session](const RecentSession &other) {
                return other.folder == session.folder && other.distro == session.distro;
            });
            if (!known)
                folders.append({{}, session.distro, session.folder, {}, {}});
        }
        showMenu(title, folders, tr("Nowhere yet. Set STACKNUDGE_CHECKOUTS_ROOT to the folder your projects are in."));
    });
}

void PanelController::showActions(const QString &title, const QList<MenuAction> &actions)
{
    showMenu(title, {}, {});
    m_actions = actions;
    emit menuChanged();
}

void PanelController::chooseFromMenu()
{
    if (m_menuIndex < m_actions.size()) {
        const auto run = m_actions[m_menuIndex].run;
        closeMenu();
        run();
        return;
    }
    if (m_menuIndex >= m_choices.size())
        return;
    const RecentSession choice = m_choices[m_menuIndex];
    closeMenu();
    if (m_launcher.open(choice))
        hide();
    else
        say(tr("Couldn't open a terminal."));
}

void PanelController::clickMenu(int index)
{
    m_menuIndex = index;
    chooseFromMenu();
}

void PanelController::performOnSettings(Action action)
{
    switch (action) {
    case Action::Enter:       m_settings.enter(); break;
    case Action::Back:        m_settings.leave(); break;
    case Action::Primary:     m_settings.activate(); break;
    case Action::StepBack:    m_settings.step(-1); break;
    case Action::StepForward: m_settings.step(1); break;
    default: break;
    }
}

void PanelController::setFieldText(const QString &text)
{
    if (text == m_fieldText)
        return;
    m_fieldText = text;
    if (m_field == "filter")
        m_history.setQuery(text);
    emit fieldTextChanged();
}

void PanelController::openField(const QString &name, const QString &text)
{
    m_field = name;
    setFieldText(text);
    emit hintsChanged();
}

// Enter keeps what was typed; for a filter that means going on with its list.
void PanelController::commitField()
{
    const QString name = std::exchange(m_field, {});
    if (name == "phrase") {
        const bool permission = addsToPrompts();
        if (m_phrases.add(permission, m_fieldText)) {
            const QList<PhraseBook::Entry> &entries = m_phrases.entries();
            m_phraseIndex = 0;
            for (int i = 0; i < entries.size(); ++i) {
                if (entries[i].permission == permission && entries[i].phrase == m_fieldText.trimmed())
                    m_phraseIndex = i;
            }
            emit phrasesChanged();
            emit phraseIndexChanged();
        } else if (!m_fieldText.trimmed().isEmpty()) {
            say(tr("That one is there already."));
        }
        setFieldText({});
    }
    if (name == "rename") {
        // The name it already goes by isn't a choice of one.
        if (m_fieldText.trimmed() != m_sessions.displayName(m_renaming))
            m_sessions.rename(m_renaming, m_fieldText);
        setFieldText({});
    }
    emit hintsChanged();
}

void PanelController::cancelField()
{
    if (isMenuOpen())
        closeMenu();
    if (std::exchange(m_recording, false)) {
        setHotkey();
        setSpeakHotkey();
    }
    // Cleared while it's still the filter, so the list comes back whole.
    setFieldText({});
    m_field.clear();
    emit hintsChanged();
}

void PanelController::recordHotkey(const QKeyEvent &key)
{
    const auto spec = HotkeySpec::fromKey(key.key(), key.modifiers());
    // Modifiers on their way to a combination, or one that can't be global.
    if (!spec)
        return;
    m_ignoreRepeatsOf = key.key();
    m_recording = false;
    GlobalHotkey &hotkey = m_recordingSpeak ? m_speakHotkey : m_hotkey;
    const QString other = m_recordingSpeak ? m_hotkeyLabel : m_settings.value("speak-hotkey");
    if (spec->label() != other && hotkey.registerKey(*spec))
        m_config.set(m_recordingSpeak ? "STACKNUDGE_SPEAK_HOTKEY" : "STACKNUDGE_PANEL_HOTKEY", spec->spec());
    else
        say(tr("%1 is taken already.").arg(spec->label()));
    setHotkey();
    setSpeakHotkey();
    emit hintsChanged();
}

void PanelController::setHotkey()
{
    const auto spec = HotkeySpec::parse(m_config.text("STACKNUDGE_PANEL_HOTKEY", "cmd+opt+n"));
    m_hotkeyLabel = spec && m_hotkey.registerKey(*spec) ? spec->label() : QString();
    m_settings.setRow("hotkey", m_hotkeyLabel.isEmpty() ? tr("Not set") : m_hotkeyLabel);
    emit hotkeyChanged();
}

void PanelController::setSpeakHotkey()
{
    const auto spec = HotkeySpec::parse(m_config.text("STACKNUDGE_SPEAK_HOTKEY", "cmd+opt+s"));
    m_settings.setRow("speak-hotkey", spec && m_speakHotkey.registerKey(*spec) ? spec->label() : tr("Not set"));
}

// Again, or with nothing selected, it stops.
void PanelController::speakSelection()
{
    if (!hasVoice()) {
        say(tr("No voices installed."));
        return;
    }
    SelectedText::read(this, [this](const QString &text) {
        stopSpeaking();
        sayAloud(text, false);
    });
}

void PanelController::changeSetting(const QString &key)
{
    if (key == "STACKNUDGE_THEME")
        emit accentChanged();
    if (key == "STACKNUDGE_EVENTS_PER_SESSION")
        m_store.setMaxPerSession(m_settings.choice(key));
    if (key.startsWith("STACKNUDGE_COMPACT_") || key == "STACKNUDGE_FLOATING_WIDGET") {
        updateWidget();
        if (m_widget)
            placeWidget();
    }
    if (key == "STACKNUDGE_VOICE_NAME")
        loadPhrases();
    if (!m_sample)
        previewSound(key);
    if (key.startsWith("STACKNUDGE_PI_"))
        setPiBudget();
    if (key == "STACKNUDGE_STALLED_MIN")
        m_sessions.setStalledAfter(m_settings.choice(key));
    if (key == "STACKNUDGE_GITHUB")
        m_lastOutcomes = {};
    if (key == "STACKNUDGE_GITHUB_ACTIVITY") {
        if (!m_settings.flag(key))
            m_gitHub.stop();
        emit tabsChanged();
        emit pageChanged();
    }
    if (key.startsWith("STACKNUDGE_GITHUB_"))
        m_lastGitHub = {};
    updatePulls();
    updateTickets();
    emit usageChanged();
}

void PanelController::triggerSetting(const QString &id)
{
    if (id == "mute") {
        toggleMute();
    } else if (id == "hotkey" || id == "speak-hotkey") {
        // Ours too: pressing it again has to reach the recorder.
        m_hotkey.unregisterKey();
        m_speakHotkey.unregisterKey();
        m_recording = true;
        m_recordingSpeak = id == "speak-hotkey";
        m_settings.setRow(id, tr("Press a shortcut\u2026"));
    } else if (id == "login") {
        Startup::setEnabled(!Startup::isEnabled());
        m_settings.setRow("login", {}, Startup::isEnabled());
    } else if (id == "phrases") {
        openPage(Page::Phrases);
    } else if (id == "clear-history") {
        m_history.clear();
    } else if (id == "config") {
        const QString path = Config::defaultPath();
        QDir().mkpath(QFileInfo(path).path());
        QFile file(path);
        // So there's something to open. Append, in case there is already.
        if (file.open(QIODevice::Append))
            file.close();
        // It has no extension for a system to go by.
#if defined(Q_OS_WIN)
        QProcess::startDetached("notepad.exe", {QDir::toNativeSeparators(path)});
#elif defined(Q_OS_MACOS)
        QProcess::startDetached("/usr/bin/open", {"-t", path});
#else
        QDesktopServices::openUrl(QUrl::fromLocalFile(path));
#endif
        hide();
    } else if (id == "website") {
        QDesktopServices::openUrl(QUrl("https://github.com/StackOneHQ/stack-nudge"));
        hide();
    } else if (id == "voice-engine") {
        fetchVoices();
    } else if (id == "slack-paste") {
        m_slack.paste(QGuiApplication::clipboard()->text());
    } else if (id == "slack-find") {
        m_slack.findMe();
    } else if (id == "slack-test") {
        m_slack.sendTest();
    } else if (id == "updates") {
        if (m_updater.isAvailable()) {
            offerUpdate(m_updater.release());
        } else if (!m_sample) {
            m_checkingByHand = true;
            m_updater.check();
        }
    } else if (id == "quit") {
        qApp->quit();
    } else {
        m_hooks.toggle(id);
    }
}

void PanelController::connectUpdater()
{
    connect(&m_server, &EventServer::quitRequested, qApp, &QCoreApplication::quit);
    connect(&m_updater, &Updater::changed, this, &PanelController::showUpdateRow);
    connect(&m_updater, &Updater::failed, this, &PanelController::say);
    connect(&m_updater, &Updater::downloaded, this, [this](const QString &installer) { m_updater.install(installer); });
    connect(&m_updater, &Updater::checked, this, [this](bool answered) {
        const bool byHand = std::exchange(m_checkingByHand, false);
        if (byHand && m_updater.isAvailable())
            offerUpdate(m_updater.release());
        else if (byHand)
            say(answered ? tr("This is the latest version.") : tr("Couldn't reach GitHub."));
        else if (m_updater.isAvailable() && std::exchange(m_announcedUpdate, m_updater.release().version) != m_updater.release().version
                 && !isMuted() && m_settings.flag("STACKNUDGE_BANNER"))
            toast(tr("StackNudge %1 is out").arg(m_announcedUpdate), tr("Install it from Settings, under App."));
    });
    showUpdateRow();
}

void PanelController::showUpdateRow()
{
    QString text;
    switch (m_updater.state()) {
    case Updater::State::Idle:        text = tr("Version %1").arg(Updater::currentVersion()); break;
    case Updater::State::Checking:    text = tr("Checking\u2026"); break;
    case Updater::State::Available:   text = tr("%1 available").arg(m_updater.release().version); break;
    case Updater::State::Downloading: text = tr("Downloading, %1%").arg(m_updater.percent()); break;
    case Updater::State::Installing:  text = tr("Installing\u2026"); break;
    }
    m_settings.setRow("updates", text);
    emit updateChanged();
}

void PanelController::offerUpdate(const Update::Release &release)
{
    const auto open = [this](const QUrl &page) {
        QDesktopServices::openUrl(page.isEmpty() ? QUrl(Update::pageUrl) : page);
        hide();
    };
    // A copy the installer didn't put here isn't the installer's to replace.
    const MenuAction get = Updater::isInstalled()
        ? MenuAction{tr("Install"), tr("StackNudge closes and opens again"), [this, release] { m_updater.download(release); }}
        : MenuAction{tr("Download"), tr("Opens the release page"), [open, release] { open(release.page); }};
    showActions(tr("StackNudge %1").arg(release.version),
                {get, {tr("What's new"), tr("Opens the release notes"), [open, release] { open(release.page); }}});
}

void PanelController::updateAgents()
{
    QList<SettingsModel::Row> rows;
    for (auto it = m_hooks.targets().cbegin(); it != m_hooks.targets().cend(); ++it) {
        SettingsModel::Row row{it.key(), it->label, SettingsModel::Row::Kind::Action, {}, false};
        switch (it->state) {
        case HookSetup::State::Missing:    row.value = tr("Not connected"); break;
        case HookSetup::State::Outdated:   row.value = tr("Needs updating"); break;
        case HookSetup::State::Connected:  row.value = tr("Connected"); row.on = true; break;
        case HookSetup::State::Unreadable: row.value = tr("Settings file isn't valid"); break;
        }
        rows.append(row);
    }
    m_settings.setAgentRows(rows);
    m_needsSetup = !rows.isEmpty() && !m_hooks.isAnyConnected();
    emit setupChanged();
}

QVariantList PanelController::usage() const
{
    const QDateTime now = QDateTime::currentDateTime();
    const bool showLeft = m_settings.flag("STACKNUDGE_QUOTA_SHOW_REMAINING");
    QVariantList cards;
    for (const UsageReading &reading : m_usage.readings()) {
        QVariantList tiers;
        for (const QuotaTier &tier : reading.tiers) {
            const bool over = tier.resetsAt.isValid() && tier.resetsAt <= now;
            QStringList notes;
            if (!tier.detail.isEmpty())
                notes.append(tier.detail);
            if (over)
                notes.append(tr("Has reset since"));
            else if (const QString reset = tier.resetLabel(now); !reset.isEmpty())
                notes.append(tr("Resets ") + reset);
            if (const QString pace = tier.paceWarning(now); !pace.isEmpty())
                notes.append(pace);
            tiers.append(QVariantMap{
                {"name", tier.name},
                {"label", showLeft ? tr("%1% left").arg(qRound(std::max(0.0, 100 - tier.used)))
                                   : tr("%1% used").arg(qRound(tier.used))},
                {"used", tier.used / 100}, {"elapsed", tier.elapsed(now)},
                {"note", notes.join(QStringLiteral(" \u00B7 "))}});
        }
        const bool stale = reading.measuredAt.secsTo(now) > 120;
        cards.append(QVariantMap{
            {"title", Usage::title(reading)}, {"plan", capitalized(reading.plan)},
            {"account", reading.account}, {"problem", reading.problem}, {"tiers", tiers},
            {"age", stale ? EventStore::ageLabel(reading.measuredAt, now) : QString()}});
    }
    return cards;
}

void PanelController::refreshUsage()
{
    m_usage.setFolders(m_config.text("STACKNUDGE_CLAUDE_CONFIG_DIRS"), m_config.text("STACKNUDGE_CODEX_HOMES"));
    setPiBudget();
    m_usage.refresh();
}

void PanelController::showPiRows()
{
    for (const char *key : {"STACKNUDGE_PI_API_BUDGET", "STACKNUDGE_PI_LOCAL_BUDGET"})
        m_settings.setHidden(key, !m_usage.hasPi());
}

void PanelController::setPiBudget()
{
    m_usage.setPiBudget({m_settings.choice("STACKNUDGE_PI_API_BUDGET"), m_settings.choice("STACKNUDGE_PI_LOCAL_BUDGET")});
}

QString PanelController::usageNote() const
{
    if (!m_settings.flag("STACKNUDGE_QUOTA_TRACKING"))
        return tr("Quota tracking is off. Turn it on in Settings, under Usage.");
    if (!m_usage.hasAnswered())
        return tr("Asking your agents\u2026");
    return Platform::hasWsl ? tr("Nothing to show. Sign in to Claude Code, Codex or Antigravity, and keep WSL running if they're in there.")
                            : tr("Nothing to show. Sign in to Claude Code, Codex or Antigravity.");
}

// One toast for each limit each time it fills past the threshold, remembered
// by when it resets so a restart doesn't repeat it.
void PanelController::checkQuotas()
{
    if (!m_settings.flag("STACKNUDGE_QUOTA_ALERTS") || !m_settings.flag("STACKNUDGE_BANNER") || isMuted())
        return;
    const QDateTime now = QDateTime::currentDateTime();
    const int threshold = m_settings.choice("STACKNUDGE_QUOTA_THRESHOLD");
    for (const UsageReading &reading : m_usage.readings()) {
        // Nothing stops when pi goes over, as it's only a budget.
        if (reading.agent == "pi")
            continue;
        for (const QuotaTier &tier : reading.tiers) {
            if (tier.used < threshold || (tier.resetsAt.isValid() && tier.resetsAt <= now))
                continue;
            const QString key = QString("quota/%1 %2 %3").arg(reading.agent, reading.accountId, tier.name)
                                    .replace(u'/', u'-').replace("quota-", "quota/");
            const qint64 period = tier.resetsAt.isValid() ? tier.resetsAt.toSecsSinceEpoch() / 3600 : now.date().toJulianDay();
            const QStringList last = m_state.value(key).toStringList();
            // Reset times wobble by a few minutes between readings.
            if (last.size() == 2 && std::abs(last[0].toLongLong() - period) <= 1 && last[1].toInt() >= threshold)
                continue;
            m_state.setValue(key, QStringList{QString::number(period), QString::number(threshold)});
            alert(tr("%1 \u00B7 %2 at %3%").arg(Usage::title(reading), tier.name).arg(qRound(tier.used)),
                  tier.resetsAt.isValid() ? tr("Resets ") + tier.resetLabel(now) : QString());
        }
    }
}

void PanelController::checkContexts()
{
    const int thresholdK = m_settings.choice("STACKNUDGE_CONTEXT_ALERT_THRESHOLD");
    for (const AgentSession &session : m_sessions.sessions()) {
        if (session.isFinished() || !m_contexts.crossed(session.sessionId, session.contextTokens, thresholdK * 1000))
            continue;
        if (m_settings.flag("STACKNUDGE_BANNER") && !isMuted() && !m_sessions.isMuted(session))
            alert(tr("%1 \u00B7 context is filling up").arg(m_sessions.displayName(session)), session.contextLabel());
    }
}

void PanelController::say(const QString &notice)
{
    m_notice = notice;
    emit noticeChanged();
    m_noticeTimer.start(5s);
}

// Once a second, but it mostly only looks at the clock.
void PanelController::tick()
{
    if (m_sample)
        return;
    const QDateTime now = QDateTime::currentDateTime();
    const auto due = [&now](const QDateTime &last, int seconds) { return !last.isValid() || last.secsTo(now) >= seconds; };
    const bool visible = m_window && m_window->isVisible();

    // Nothing is scanned for while neither is showing, and not often for the
    // widget, or WSL could never go idle and shut down.
    const bool floating = m_widget && m_widget->isVisible();
    if ((visible && due(m_lastScan, m_page == Page::Sessions ? 3 : 10)) || (floating && due(m_lastScan, 30))) {
        m_lastScan = now;
        m_scanner.scan();
    }
    if (visible && onGraph() && m_page == Page::Usage && !m_tokens.isBusy() && due(m_lastTokens, m_tokens.secondsBetween())) {
        m_lastTokens = now;
        m_tokens.refresh();
    }
    if (visible && m_page == Page::Outcomes && !m_outcomes.isBusy() && due(m_lastOutcomes, 120)) {
        m_lastOutcomes = now;
        m_outcomes.refresh(m_settings.flag("STACKNUDGE_GITHUB"));
    }
    if (m_settings.flag("STACKNUDGE_GITHUB_ACTIVITY") && !m_gitHub.isBusy() && due(m_lastGitHub, gitHubSeconds)) {
        m_lastGitHub = now;
        m_gitHub.refresh(m_settings.flag("STACKNUDGE_GITHUB_TEAM_REVIEWS"));
    }
    // A copy built from source only looks when asked to.
    if (Updater::isInstalled() && !m_updater.isBusy() && due(m_lastUpdateCheck, 2 * 3600)) {
        m_lastUpdateCheck = now;
        m_updater.check();
    }
    const int pollSeconds = visible && m_page == Page::Usage ? 60 : m_settings.choice("STACKNUDGE_USAGE_POLL_MIN") * 60;
    if (m_settings.flag("STACKNUDGE_QUOTA_TRACKING") && due(m_lastUsage, pollSeconds)) {
        m_lastUsage = now;
        refreshUsage();
    }
    if (now.time().second() % 5 == 0) {
        if (visible)
            m_store.refreshAges();
        if (isMuted())
            emit muteChanged();
        if (floating) {
            emit widgetChanged();
            // The screen or the taskbar may have changed.
            if (!m_draggingWidget)
                placeWidget();
        }
        m_slack.tick();
        remind();
    }
}

void PanelController::showSample(const QString &page)
{
    m_sample = true;
    for (const Page known : tabPages()) {
        if (nameOf(known) == page)
            openPage(known);
    }
    if (page == "history")
        openPage(Page::History);
    if (page == "phrases")
        openPage(Page::Phrases);
    if (page == "sounds") {
        openPage(Page::Settings);
        m_settings.openCategory("Notifications");
        m_settings.moveRow(7);
    }
    if (page == "slack") {
        openPage(Page::Settings);
        m_settings.openCategory("Slack");
    }
    if (page == "app") {
        openPage(Page::Settings);
        m_settings.openCategory("App");
        offerUpdate({"99.0.0", {}, {}, {}, {}});
    }
    if (page == "graph") {
        openTab(2);
        performOnUsage(Action::StepForward);
    }
    if (page == "tickets") {
        openTab(3);
        performOnOutcomes(Action::Enter);
    }
    if (page == "resume") {
        openTab(1);
        const QDateTime now = QDateTime::currentDateTime();
        showMenu(tr("Resume a session"), {{{}, "Ubuntu", "/src/web-app", "Speed up the checkout page", now.addSecs(-5400)},
                                          {{}, "Ubuntu", "/src/api", "Fix the flaky login test", now.addDays(-1)},
                                          {{}, {}, "C:\\src\\infra", "Move the backups to the new bucket", now.addDays(-3)}}, {});
    }
    show();
}

// The panel stays up while other events remain, so a queue of prompts can be
// worked through.
void PanelController::answer(EventServer::Reply reply)
{
    const NudgeEvent *event = m_store.selected();
    if (!event)
        return;
    const QUuid id = event->id;
    m_server.reply(id, reply);
    m_store.remove(id);
    if (m_store.count() == 0 && !m_settings.flag("STACKNUDGE_KEEP_OPEN_WHEN_EMPTY"))
        hide();
}

// Also hands a waiting prompt back to the agent: Codex draws its own only once
// the hook returns.
void PanelController::openTerminal(const QUuid &id)
{
    const NudgeEvent *found = m_store.find(id);
    if (!found)
        return;
    if (found->isFeed()) {
        openFeed(id);
        return;
    }
    const NudgeEvent event = *found;
    m_server.reply(id, EventServer::Reply::Release);
    m_store.remove(id);
    // Before hiding, while we hold the foreground and may give it away.
    TerminalFocus::focus(event);
    hide();
}

// Its link, and it stays listed, read. Without one it's simply done with.
void PanelController::openFeed(const QUuid &id)
{
    const QString url = m_store.find(id)->url;
    if (url.isEmpty()) {
        m_store.remove(id);
        if (m_store.count() == 0 && !m_settings.flag("STACKNUDGE_KEEP_OPEN_WHEN_EMPTY"))
            hide();
        return;
    }
    m_store.setRead(id, true);
    openLink(url);
}

void PanelController::clickComment(int row, int comment)
{
    m_store.setSelectedIndex(row);
    const NudgeEvent *event = m_store.selected();
    if (!event || comment >= event->members.size() || event->members[comment].url.isEmpty())
        return;
    const QString url = event->members[comment].url;
    m_store.setRead(event->id, true);
    openLink(url);
}

void PanelController::openSession(const AgentSession &session)
{
    const QString name = m_sessions.displayName(session);
    TerminalFocus::focus(session, this, [this, name](bool found) {
        if (found)
            hide();
        else
            say(tr("Couldn't open the terminal for %1.").arg(name));
    });
}

void PanelController::snooze(int minutes)
{
    const NudgeEvent *event = m_store.selected();
    if (!event || !event->isBlocking)
        return;
    const QUuid id = event->id;
    const QDateTime until = QDateTime::currentDateTime().addSecs(minutes * 60);
    m_store.setSnoozedUntil(id, until);
    QTimer::singleShot(std::chrono::minutes(minutes), this, [this, id, until] {
        const NudgeEvent *snoozed = m_store.find(id);
        // Snoozed again since, or no longer waiting.
        if (!snoozed || !snoozed->isBlocking || snoozed->snoozedUntil != until)
            return;
        m_store.setSnoozedUntil(id, {});
        notify(*m_store.find(id));
    });
}

void PanelController::toggleMute()
{
    if (isMuted()) {
        m_mute.stop();
        emit muteChanged();
        updateTray();
    } else {
        muteFor(m_settings.choice("STACKNUDGE_MUTE_DURATION_MIN"));
    }
}

void PanelController::muteFor(int minutes)
{
    m_mute.start(std::chrono::minutes(minutes));
    stopSpeaking();
    emit muteChanged();
    updateTray();
}

bool PanelController::add(const NudgeEvent &event)
{
    if (!m_store.append(event))
        return false;
    if (m_settings.flag("STACKNUDGE_EVENT_HISTORY"))
        m_history.append(EventRecord::from(event));
    return true;
}

void PanelController::receive(const NudgeEvent &event)
{
    if (!add(event))
        return;
    if (event.isBlocking)
        m_reminders.insert(event.id, {QDateTime::currentDateTime()});
    notify(event);
    notifySlack(event, false);
    if (event.isFeed())
        return;
    if (event.kind == NudgeEvent::Kind::Stop && !m_sample)
        m_outcomes.capture(event.distro, event.projectPath, AgentSessions::canonicalAgent(event.agent), event.sessionId);
    // Its agent is up, so looking can't wake anything, and its context has
    // just grown.
    if (!m_sample && m_settings.choice("STACKNUDGE_CONTEXT_ALERT_THRESHOLD") > 0)
        m_scanner.scan();
}

void PanelController::notify(const NudgeEvent &event, const QString &prefix)
{
    if (isMuted())
        return;
    const bool banner = m_settings.flag("STACKNUDGE_BANNER");
    if (event.isFeed()) {
        if (banner)
            toast(event.title, event.message, event.id);
        return;
    }
    if (m_sessions.isMuted(event))
        return;
    const bool permission = event.kind == NudgeEvent::Kind::Permission;
    if (!speaks())
        chime(permission);
    // You're looking at it, so a sound is enough.
    if (m_settings.flag("STACKNUDGE_MUTE_WHEN_FOCUSED") && TerminalFocus::isFocused(event))
        return;
    const QString name = m_sessions.nameFor(event);
    if (speaks())
        speak(name, permission);
    if (banner)
        toast(name.isEmpty() ? event.title : event.title + QStringLiteral(" \u00B7 ") + name, prefix + event.message, event.id);
}

// Apart from notify(): a mute, or looking at the terminal, is about here.
void PanelController::notifySlack(const NudgeEvent &event, bool isReminder)
{
    if (!m_sample)
        m_slack.notify(event, m_sessions.nameFor(event), m_sessions.isMuted(event), isReminder);
}

void PanelController::toast(const QString &title, const QString &message, const QUuid &event)
{
    m_toastEvent = event;
    Toast::show(m_tray, title, message);
}

void PanelController::alert(const QString &title, const QString &message)
{
    chime(false);
    toast(title, message);
}

// A voice takes the sound's place.
bool PanelController::speaks() const
{
    return m_settings.flag("STACKNUDGE_VOICE") && hasVoice();
}

bool PanelController::hasVoice() const
{
    return !m_settings.text("STACKNUDGE_VOICE_NAME").isEmpty();
}

void PanelController::sayAloud(const QString &text, bool isPhrase)
{
    const QString voice = m_settings.text("STACKNUDGE_VOICE_NAME");
    const double speed = m_settings.text("STACKNUDGE_VOICE_SPEED").toDouble();
    if (KokoroVoices::contains(voice))
        m_voices.speak({text, voice, speed, !isPhrase});
    else
        m_speaker.speak(text, voice, speed);
}

void PanelController::stopSpeaking()
{
    m_speaker.stop();
    m_voices.stop();
}

void PanelController::updateVoices()
{
    QStringList names = m_speaker.voices();
    if (m_voices.isInstalled() && m_voices.hasModel())
        names += KokoroVoices::names();
    if (names != m_settings.options("STACKNUDGE_VOICE_NAME")) {
        m_settings.setOptions("STACKNUDGE_VOICE_NAME", names);
        loadPhrases();
    }
    using enum VoiceEngine::State;
    QString text = m_voices.hasModel() ? tr("Installed") : tr("Download, 354 MB");
    if (m_voices.state() == Downloading)
        text = tr("%1%, \u23CE cancels").arg(m_voices.percent());
    else if (m_voices.state() == Failed)
        text = tr("Not working, \u23CE tries again");
    m_settings.setHidden("voice-engine", !m_voices.isInstalled());
    m_settings.setRow("voice-engine", text);
}

void PanelController::fetchVoices()
{
    using enum VoiceEngine::State;
    if (m_voices.state() == Downloading)
        m_voices.cancelDownload();
    else if (!m_voices.hasModel() || m_voices.state() == Failed)
        m_voices.download();
    else
        say(tr("Choose one under Voice, above."));
}

void PanelController::chime(bool permission)
{
    if (m_settings.flag("STACKNUDGE_SOUND"))
        Speaker::play(m_settings.text(permission ? "STACKNUDGE_SOUND_PERMISSION" : "STACKNUDGE_SOUND_STOP"));
}

void PanelController::speak(const QString &name, bool permission)
{
    const QString called = name.isEmpty() ? tr("your agent") : PhraseBook::spokenName(name);
    const QString phrase = m_phrases.choose(permission);
    sayAloud(phrase.isEmpty() ? called : PhraseBook::fill(phrase, called), true);
}

// What was just chosen, so there's no guessing from its name.
void PanelController::previewSound(const QString &key)
{
    if (key == "STACKNUDGE_SOUND_STOP" || key == "STACKNUDGE_SOUND_PERMISSION") {
        Speaker::play(m_settings.text(key));
    } else if (key.startsWith("STACKNUDGE_VOICE")) {
        stopSpeaking();
        if (key != "STACKNUDGE_VOICE" || speaks())
            speak("stack-nudge", false);
    }
}

// A prompt that's still waiting gets mentioned again, a few times.
void PanelController::remind()
{
    const int minutes = m_settings.choice("STACKNUDGE_REMIND_MIN");
    const QDateTime now = QDateTime::currentDateTime();
    for (auto it = m_reminders.begin(); it != m_reminders.end();) {
        const NudgeEvent *event = m_store.find(it.key());
        if (!event || !event->isBlocking || it->sent >= maxReminders) {
            it = m_reminders.erase(it);
            continue;
        }
        const bool snoozed = event->snoozedUntil > now;
        if (snoozed)
            it->lastShown = now;
        else if (minutes > 0 && it->lastShown.secsTo(now) >= minutes * 60) {
            it->lastShown = now;
            ++it->sent;
            notifySlack(*event, true);
            notify(*event, tr("Still waiting after %1 min \u00B7 ").arg(event->timestamp.secsTo(now) / 60));
        }
        ++it;
    }
}

void PanelController::updateTray()
{
    const int pending = m_store.pendingCount();
    m_tray.setToolTip(isMuted() ? tr("StackNudge: muted")
                      : pending ? tr("StackNudge: %1 waiting").arg(pending) : tr("StackNudge"));
}
