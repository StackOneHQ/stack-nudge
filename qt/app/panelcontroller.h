#pragma once

#include "config.h"
#include "eventlog.h"
#include "eventserver.h"
#include "eventstore.h"
#include "githubwatch.h"
#include "globalhotkey.h"
#include "hookinstaller.h"
#include "outcomeprobe.h"
#include "phrases.h"
#include "sessionlauncher.h"
#include "sessionscanner.h"
#include "sessionstore.h"
#include "settingsmodel.h"
#include "slacknotifier.h"
#include "speaker.h"
#include "tokenhistory.h"
#include "updater.h"
#include "usageprobe.h"
#include "voiceengine.h"

#include <QColor>
#include <QObject>
#include <QPointer>
#include <QQuickWindow>
#include <QSettings>
#include <QSystemTrayIcon>
#include <QTimer>

#include <optional>

class QMenu;

// Owns the stores, the panel window and the tray icon, and turns keys, clicks
// and hook traffic into actions on them.
class PanelController : public QObject
{
    Q_OBJECT
    Q_PROPERTY(EventStore *store READ store CONSTANT)
    Q_PROPERTY(EventLog *history READ history CONSTANT)
    Q_PROPERTY(SessionStore *sessions READ sessions CONSTANT)
    Q_PROPERTY(SettingsModel *settings READ settings CONSTANT)
    Q_PROPERTY(QString page READ pageName NOTIFY pageChanged)
    Q_PROPERTY(int tab READ tab NOTIFY pageChanged)
    Q_PROPERTY(QStringList tabs READ tabs NOTIFY tabsChanged)
    Q_PROPERTY(QString hotkeyLabel READ hotkeyLabel NOTIFY hotkeyChanged)
    Q_PROPERTY(QString muteLabel READ muteLabel NOTIFY muteChanged)
    Q_PROPERTY(QVariantList hints READ hints NOTIFY hintsChanged)
    Q_PROPERTY(bool canCancel READ canCancel NOTIFY hintsChanged)
    // The text field in use ("rename" or "filter"), and what's in it.
    Q_PROPERTY(QString field READ field NOTIFY hintsChanged)
    Q_PROPERTY(QString fieldText READ fieldText WRITE setFieldText NOTIFY fieldTextChanged)
    Q_PROPERTY(QVariantList usage READ usage NOTIFY usageChanged)
    Q_PROPERTY(QString usageNote READ usageNote NOTIFY usageChanged)
    // The Usage page's panes: the limits, then a graph for each agent.
    Q_PROPERTY(bool onGraph READ onGraph NOTIFY graphChanged)
    Q_PROPERTY(QVariantMap graph READ graph NOTIFY graphChanged)
    Q_PROPERTY(bool onTickets READ onTickets NOTIFY outcomesChanged)
    Q_PROPERTY(QVariantMap outcomes READ outcomes NOTIFY outcomesChanged)
    Q_PROPERTY(QVariantList tickets READ tickets NOTIFY outcomesChanged)
    Q_PROPERTY(int ticketIndex READ ticketIndex NOTIFY ticketIndexChanged)
    Q_PROPERTY(QVariantList pullRequests READ pullRequests NOTIFY pullsChanged)
    Q_PROPERTY(int pullIndex READ pullIndex NOTIFY pullIndexChanged)
    // What the page says when there's nothing in it.
    Q_PROPERTY(QString pullNote READ pullNote NOTIFY pullsChanged)
    Q_PROPERTY(QVariantList phrases READ phrases NOTIFY phrasesChanged)
    Q_PROPERTY(int phraseIndex READ phraseIndex NOTIFY phraseIndexChanged)
    Q_PROPERTY(QString phraseHelp READ phraseHelp NOTIFY phraseIndexChanged)
    // The chips over Events, All or None first. Empty until there's a choice.
    Q_PROPERTY(QVariantList filterChips READ filterChips NOTIFY filterChanged)
    Q_PROPERTY(int filterIndex READ filterIndex NOTIFY filterIndexChanged)
    Q_PROPERTY(QColor accent READ accent NOTIFY accentChanged)
    Q_PROPERTY(QVariantMap widget READ widget NOTIFY widgetChanged)
    Q_PROPERTY(bool menuOpen READ isMenuOpen NOTIFY menuChanged)
    Q_PROPERTY(QString menuTitle READ menuTitle NOTIFY menuChanged)
    Q_PROPERTY(QString menuNote READ menuNote NOTIFY menuChanged)
    Q_PROPERTY(QVariantList menuItems READ menuItems NOTIFY menuChanged)
    Q_PROPERTY(int menuIndex READ menuIndex NOTIFY menuIndexChanged)
    Q_PROPERTY(QString notice READ notice NOTIFY noticeChanged)
    Q_PROPERTY(bool updateAvailable READ isUpdateAvailable NOTIFY updateChanged)
    Q_PROPERTY(bool needsSetup READ needsSetup NOTIFY setupChanged)

public:
    explicit PanelController(QObject *parent = nullptr);

    bool listen();
    void setWindow(QQuickWindow *window);
    void setWidget(QQuickWindow *window);

    EventStore *store() { return &m_store; }
    EventLog *history() { return &m_history; }
    SessionStore *sessions() { return &m_sessions; }
    SettingsModel *settings() { return &m_settings; }
    UsageProbe *usageProbe() { return &m_usage; }
    OutcomeProbe *outcomeProbe() { return &m_outcomes; }
    TokenHistory *tokenHistory() { return &m_tokens; }
    GitHubWatch *gitHub() { return &m_gitHub; }
    QString pageName() const { return nameOf(m_page); }
    int tab() const;
    QStringList tabs() const;
    QString hotkeyLabel() const { return m_hotkeyLabel; }
    QString muteLabel() const;
    QVariantList hints() const;
    bool canCancel() const { return m_recording || isMenuOpen() || !m_field.isEmpty(); }
    QString field() const { return m_field; }
    QString fieldText() const { return m_fieldText; }
    void setFieldText(const QString &text);
    QVariantList usage() const;
    QString usageNote() const;
    bool onGraph() const { return m_usagePane > 0; }
    QVariantMap graph() const;
    bool onTickets() const { return m_onTickets; }
    QVariantMap outcomes() const;
    QVariantList tickets() const;
    int ticketIndex() const { return m_ticketIndex; }
    QVariantList pullRequests() const;
    int pullIndex() const { return m_pullIndex; }
    QString pullNote() const;
    QVariantList phrases() const;
    int phraseIndex() const { return m_phraseIndex; }
    QString phraseHelp() const;
    QVariantList filterChips() const;
    int filterIndex() const;
    QColor accent() const;
    QVariantMap widget() const;
    bool isMenuOpen() const { return !m_menuTitle.isEmpty(); }
    QString menuTitle() const { return m_menuTitle; }
    QString menuNote() const { return m_menuNote; }
    QVariantList menuItems() const;
    int menuIndex() const { return m_menuIndex; }
    void showMenu(const QString &title, const QList<RecentSession> &choices, const QString &note);
    // One of things to do, rather than of sessions.
    struct MenuAction { QString label; QString detail; std::function<void()> run; };
    void showActions(const QString &title, const QList<MenuAction> &actions);
    void offerUpdate(const Update::Release &release);
    QString notice() const { return m_notice; }
    bool isUpdateAvailable() const { return m_updater.isAvailable(); }
    bool needsSetup() const { return m_needsSetup; }

    Q_INVOKABLE void openTab(int index);
    Q_INVOKABLE void clickRow(int row);
    Q_INVOKABLE void clickCategory(int index);
    Q_INVOKABLE void clickMenu(int index);
    Q_INVOKABLE void clickChip(int index, bool only);
    Q_INVOKABLE void openFromWidget() { show(); }
    Q_INVOKABLE void grabWidget();
    Q_INVOKABLE void dragWidget();
    Q_INVOKABLE void dropWidget();
    Q_INVOKABLE void clickComment(int row, int comment);

    void show();
    void toggle();
    void showSample(const QString &page);

    bool eventFilter(QObject *watched, QEvent *event) override;

signals:
    void pageChanged();
    void hotkeyChanged();
    void muteChanged();
    void hintsChanged();
    void fieldTextChanged();
    void usageChanged();
    void noticeChanged();
    void graphChanged();
    void outcomesChanged();
    void ticketIndexChanged();
    void tabsChanged();
    void pullsChanged();
    void pullIndexChanged();
    void phrasesChanged();
    void phraseIndexChanged();
    void filterChanged();
    void filterIndexChanged();
    void accentChanged();
    void widgetChanged();
    void menuChanged();
    void menuIndexChanged();
    void updateChanged();
    void setupChanged();
    // Some pages scroll rather than select. `edge` is -1 for the top, 1
    // for the bottom and 0 for a step of `delta` rows.
    void scrollPage(int delta, int edge);

private:
    // A ticket or repo, or one of its branches.
    struct TicketRow { QStringList branches; QString ticket; QString url; QVariantMap shown; };
    struct Reminder { QDateTime lastShown; int sent = 0; };

    static QString nameOf(Keys::Page page);
    QList<Keys::Page> tabPages() const;
    bool handleKey(const QKeyEvent &key);
    void perform(Keys::Action action);
    void performOnEvents(Keys::Action action);
    void performOnChips(Keys::Action action);
    QStringList filterKeys() const;
    void applyChip(const QString &key, bool only);
    void performOnSessions(Keys::Action action);
    void performOnSettings(Keys::Action action);
    void performOnUsage(Keys::Action action);
    void performOnOutcomes(Keys::Action action);
    void performOnPhrases(Keys::Action action);
    bool addsToPrompts() const;
    void loadPhrases();
    void updateTickets();
    void updatePulls();
    void openLink(const QString &url);
    void offerRecent();
    void offerFolders();
    void chooseFromMenu();
    void closeMenu();
    QStringList graphAgents() const;
    void move(Keys::Action action);
    void openPage(Keys::Page page);
    void openField(const QString &name, const QString &text);
    void commitField();
    void cancelField();
    void recordHotkey(const QKeyEvent &key);
    void setHotkey();
    void setSpeakHotkey();
    void speakSelection();
    void fillTrayMenu(QMenu *menu);
    void changeSetting(const QString &key);
    void triggerSetting(const QString &id);
    void updateAgents();
    void connectUpdater();
    void showUpdateRow();

    void answer(EventServer::Reply reply);
    void openTerminal(const QUuid &id);
    void openSession(const AgentSession &session);
    void openFeed(const QUuid &id);
    void snooze(int minutes);
    void toggleMute();
    void muteFor(int minutes);
    bool isMuted() const { return m_mute.isActive(); }
    void receive(const NudgeEvent &event);
    bool add(const NudgeEvent &event);
    void notify(const NudgeEvent &event, const QString &prefix = {});
    void notifySlack(const NudgeEvent &event, bool isReminder);
    void toast(const QString &title, const QString &message, const QUuid &event = {});
    // One with a sound of its own, for what no agent said.
    void alert(const QString &title, const QString &message);
    void chime(bool permission);
    void speak(const QString &name, bool permission);
    bool speaks() const;
    bool hasVoice() const;
    void refreshUsage();
    void showPiRows();
    void setPiBudget();
    // Anything but a phrase may have file names and the like in it.
    void sayAloud(const QString &text, bool isPhrase);
    void stopSpeaking();
    void updateVoices();
    void fetchVoices();
    void previewSound(const QString &key);
    void remind();
    void checkQuotas();
    void checkContexts();
    void say(const QString &notice);
    void tick();
    void hide();
    void placeWindow();
    bool wantsWidget() const;
    void updateWidget();
    void placeWidget();
    void windowMoved();
    void savePosition();
    void updateTray();

    Config m_config;
    SettingsModel m_settings;
    EventStore m_store;
    EventLog m_history;
    SessionStore m_sessions;
    EventServer m_server;
    SessionScanner m_scanner;
    UsageProbe m_usage;
    TokenHistory m_tokens;
    OutcomeProbe m_outcomes;
    GitHubWatch m_gitHub;
    SessionLauncher m_launcher;
    ContextAlerts m_contexts;
    HookInstaller m_hooks;
    Updater m_updater;
    SlackNotifier m_slack;
    bool m_checkingByHand = false;
    QString m_announcedUpdate;
    Speaker m_speaker;
    VoiceEngine m_voices{stackNudgeDir() + "/voice-engine"};
    PhraseBook m_phrases;
    int m_phraseIndex = 0;
    GlobalHotkey m_hotkey{1};
    GlobalHotkey m_speakHotkey{2};
    QString m_hotkeyLabel;
    QSystemTrayIcon m_tray;
    QPointer<QQuickWindow> m_window;
    QPointer<QQuickWindow> m_widget;
    QPoint m_widgetGrip;
    bool m_draggingWidget = false;

    Keys::Page m_page = Keys::Page::Events;
    QString m_field;
    QString m_fieldText;
    AgentSession m_renaming;
    bool m_recording = false;
    bool m_recordingSpeak = false;    // that shortcut rather than the panel's
    bool m_onChips = false;
    QString m_chip;             // the one last used; empty is All or None
    bool m_onTickets = false;
    int m_outcomeWindow = 1;
    int m_ticketIndex = 0;
    bool m_ticketsHidden = false;
    QList<TicketRow> m_tickets;
    QList<GitHubFeed::Row> m_pulls;
    int m_pullIndex = 0;
    // Clearing a feed asks first; the next key answers.
    bool m_confirmingClear = false;
    int m_usagePane = 0;
    int m_metric = 0;
    int m_graphWindow = 2;
    QString m_menuTitle;
    QString m_menuNote;
    QList<RecentSession> m_choices;
    QList<MenuAction> m_actions;
    int m_menuIndex = 0;
    // An answer for a menu that has been closed since is dropped.
    int m_menuRequest = 0;
    // The key that closed a field may still be held; its repeats aren't meant
    // for the page behind.
    int m_ignoreRepeatsOf = 0;
    QString m_notice;
    bool m_needsSetup = false;
    bool m_sample = false;

    // Where the user last left the panel. Written once a move settles.
    QSettings m_state;
    std::optional<QPoint> m_position;
    QTimer m_savePosition;
    QTimer m_mute;
    QTimer m_tick;
    QTimer m_noticeTimer;
    QDateTime m_lastScan;
    QDateTime m_lastUsage;
    QDateTime m_lastTokens;
    QDateTime m_lastOutcomes;
    QDateTime m_lastGitHub;
    QDateTime m_lastUpdateCheck;
    QHash<QUuid, Reminder> m_reminders;
    // What a click on the toast now showing is about.
    QUuid m_toastEvent;
};
