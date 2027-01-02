#include "settingsmodel.h"

#include "kokorovoices.h"
#include "platform.h"
#include "usagehistory.h"

#include <algorithm>

namespace {

struct Spec
{
    const char *category;
    const char *id;
    const char *label;
    enum { Toggle, Choice, Named, Action, Info } kind;
    int fallback = 0;
    QList<int> options = {};
    const char *unit = "";
    const char *name = "";  // a named choice's fallback, or how a number's 0 reads
};

// A unit that shortens the number too: "1.5M tokens".
constexpr char tokens[] = " tokens";

const QList<Spec> &specs()
{
    static const QList<int> piBudgets{0, 250'000, 500'000, 1'000'000, 1'500'000, 2'000'000, 3'000'000, 5'000'000, 10'000'000};
    static const QList<Spec> all{
        {"Notifications", "STACKNUDGE_BANNER", "Notifications", Spec::Toggle, 1},
        {"Notifications", "STACKNUDGE_MUTE_WHEN_FOCUSED", "Mute when focused", Spec::Toggle, 1},
        {"Notifications", "mute", "Mute everything", Spec::Action},
        {"Notifications", "STACKNUDGE_MUTE_DURATION_MIN", "Mute for", Spec::Choice, 30, {15, 30, 60, 120}, " min"},
        // Nothing past 5: an agent takes a prompt back after nine minutes.
        {"Notifications", "STACKNUDGE_REMIND_MIN", "Remind unanswered", Spec::Choice, 2, {0, 1, 2, 5}, " min"},
        {"Notifications", "STACKNUDGE_STALLED_MIN", "Flag stalled after", Spec::Choice, 0, {0, 10, 20, 30, 60}, " min"},
        {"Notifications", "STACKNUDGE_SOUND", "Sound", Spec::Toggle, 1},
        {"Notifications", "STACKNUDGE_SOUND_STOP", "When an agent is done", Spec::Named, 0, {}, "", Platform::stopSound},
        {"Notifications", "STACKNUDGE_SOUND_PERMISSION", "When it needs approval", Spec::Named, 0, {}, "", Platform::permissionSound},
        {"Voice", "STACKNUDGE_VOICE", "Say it aloud, instead of a sound", Spec::Toggle, 0},
        {"Voice", "STACKNUDGE_VOICE_NAME", "Voice", Spec::Named},
        {"Voice", "STACKNUDGE_VOICE_SPEED", "Speed", Spec::Named, 0, {}, "", "1.1"},
        {"Voice", "voice-engine", "Stackvox voices", Spec::Action},
        {"Voice", "speak-hotkey", "Read the selection aloud", Spec::Action},
        {"Voice", "phrases", "Edit phrases", Spec::Action},
        {"Agents", "agents", "", Spec::Info},
        {"Usage", "STACKNUDGE_QUOTA_TRACKING", "Quota tracking", Spec::Toggle, 1},
        {"Usage", "STACKNUDGE_QUOTA_ALERTS", "Quota alerts", Spec::Toggle, 1},
        {"Usage", "STACKNUDGE_QUOTA_THRESHOLD", "Alert at", Spec::Choice, 80, {50, 70, 80, 90, 95}, "%"},
        {"Usage", "STACKNUDGE_USAGE_POLL_MIN", "Check every", Spec::Choice, 5, {1, 2, 5, 10, 15, 30}, " min"},
        {"Usage", "STACKNUDGE_CONTEXT_ALERT_THRESHOLD", "Context alert at", Spec::Choice, 0,
         {0, 100, 150, 175, 200, 300, 500, 750}, "K tokens"},
        {"Usage", "STACKNUDGE_QUOTA_SHOW_REMAINING", "Show what's left", Spec::Toggle, 0},
        {"Usage", "STACKNUDGE_PI_API_BUDGET", "pi budget a day, paid models", Spec::Choice, 1'500'000, piBudgets, tokens},
        {"Usage", "STACKNUDGE_PI_LOCAL_BUDGET", "pi budget a day, local models", Spec::Choice, 500'000, piBudgets, tokens},
        {"Appearance", "STACKNUDGE_THEME", "Accent colour", Spec::Named, 0, {}, "", "blue"},
        {"Appearance", "STACKNUDGE_FLOATING_WIDGET", "Floating widget", Spec::Named, 0, {}, "", "off"},
        {"Appearance", "STACKNUDGE_COMPACT_CONTENT", "Widget shows", Spec::Named, 0, {}, "", "sessions"},
        {"Appearance", "STACKNUDGE_COMPACT_SNAP", "Snap to corners", Spec::Toggle, 1},
        {"Appearance", "STACKNUDGE_COMPACT_CORNER", "Widget corner", Spec::Named, 0, {}, "", "tr"},
        {"Appearance", "STACKNUDGE_COMPACT_ALPHA", "Widget opacity", Spec::Named, 0, {}, "%", "1.0"},
        {"Panel", "hotkey", "Shortcut", Spec::Action},
        {"Panel", "login", "Start at login", Spec::Action},
        {"Panel", "STACKNUDGE_PANEL_PIN", "Stay open when you click away", Spec::Toggle, 1},
        {"Panel", "STACKNUDGE_KEEP_OPEN_WHEN_EMPTY", "Keep open when empty", Spec::Toggle, 0},
        {"Events", "STACKNUDGE_EVENTS_PER_SESSION", "Events per session", Spec::Choice, 5, {3, 5, 10, 20, 50}},
        {"Events", "STACKNUDGE_EVENT_HISTORY", "Keep a history", Spec::Toggle, 1},
        {"Events", "clear-history", "Clear history", Spec::Action},
        {"GitHub", "STACKNUDGE_GITHUB", "Pull requests in Outcomes", Spec::Toggle, 0},
        {"GitHub", "STACKNUDGE_GITHUB_ACTIVITY", "GitHub activity and PRs tab", Spec::Toggle, 0},
        {"GitHub", "STACKNUDGE_GITHUB_TEAM_REVIEWS", "Reviews asked of your teams", Spec::Toggle, 1},
        {"GitHub", "STACKNUDGE_HIDE_SHIPPED", "Hide what has shipped in Outcomes", Spec::Toggle, 0},
        {"Slack", "slack-paste", "Paste Slack setup", Spec::Action},
        {"Slack", "slack-find", "Who to message", Spec::Action},
        {"Slack", "slack-test", "Send a test message", Spec::Action},
        {"Slack", "STACKNUDGE_SLACK", "Slack messages", Spec::Toggle, 0},
        {"Slack", "STACKNUDGE_SLACK_IDLE_MIN", "Once you're away for", Spec::Choice, 5,
         {0, 5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60}, " min", "Any time"},
        {"Slack", "STACKNUDGE_SLACK_STOP", "Finished turns too", Spec::Toggle, 0},
        {"Slack", "STACKNUDGE_SLACK_DETAIL", "Include what it's asking", Spec::Toggle, 0},
        {"App", "updates", "Updates", Spec::Action},
        {"App", "config", "Open config file", Spec::Action},
        {"App", "website", "Open the project page", Spec::Action},
        {"App", "quit", "Quit StackNudge", Spec::Action},
    };
    return all;
}

const Spec *specFor(const QString &id)
{
    for (const Spec &spec : specs()) {
        if (id == QLatin1String(spec.id))
            return &spec;
    }
    return nullptr;
}

}

SettingsModel::SettingsModel(Config &config, QObject *parent) : QObject(parent), m_config(config) {}

QStringList SettingsModel::categories() const
{
    QStringList names;
    for (const Spec &spec : specs()) {
        if (!names.contains(QLatin1String(spec.category)))
            names.append(QLatin1String(spec.category));
    }
    return names;
}

bool SettingsModel::flag(const QString &key) const
{
    const Spec *spec = specFor(key);
    return spec && m_config.flag(key, spec->fallback);
}

int SettingsModel::choice(const QString &key) const
{
    const Spec *spec = specFor(key);
    return spec ? m_config.choice(key, spec->options, spec->fallback) : 0;
}

// How a named choice reads in its row.
static QString shownAs(const Spec &spec, const QString &value)
{
    static const QHash<QString, QString> names{
        {"blue", "Blue"}, {"cyan", "Cyan"}, {"violet", "Violet"}, {"mint", "Mint"}, {"rose", "Rose"}, {"system", "The system's"},
        {"off", "Off"}, {"pill", "Pill"}, {"sessions", "Usage and sessions"}, {"usage", "Usage"},
        {"tl", "Top left"}, {"tr", "Top right"}, {"bl", "Bottom left"}, {"br", "Bottom right"}};
    if (KokoroVoices::contains(value))
        return KokoroVoices::label(value);
    return *spec.unit == '%' ? QString::number(qRound(value.toDouble() * 100)) + u'%' : names.value(value, value);
}

QString SettingsModel::text(const QString &key) const
{
    const QStringList options = m_options.value(key);
    const QString saved = m_config.text(key);
    if (options.contains(saved))
        return saved;
    // A number may be spelled another way, "1.10" by the macOS app.
    bool isNumber = false;
    const double number = saved.toDouble(&isNumber);
    for (const QString &option : options) {
        if (isNumber && qFuzzyCompare(option.toDouble(), number))
            return option;
    }
    const QString fallback = specFor(key) ? QLatin1String(specFor(key)->name) : QString();
    return options.contains(fallback) ? fallback : options.value(0);
}

void SettingsModel::setOptions(const QString &key, const QStringList &options)
{
    m_options.insert(key, options);
    emit changed();
}

QList<SettingsModel::Row> SettingsModel::currentRows() const
{
    QList<Row> rows;
    const QString name = categories().value(m_category);
    if (name == "Agents")
        return m_agents;
    for (const Spec &spec : specs()) {
        if (name != QLatin1String(spec.category))
            continue;
        const QString id = QLatin1String(spec.id);
        if (m_hidden.contains(id))
            continue;
        Row row{id, QLatin1String(spec.label), Row::Kind::Action, {}, false};
        if (spec.kind == Spec::Toggle) {
            row.kind = Row::Kind::Toggle;
            row.on = flag(id);
        } else if (spec.kind == Spec::Choice) {
            row.kind = Row::Kind::Choice;
            const int value = choice(id);
            row.value = value == 0 ? (*spec.name ? QString::fromLatin1(spec.name) : QStringLiteral("Off")) : (spec.unit == tokens ? UsageHistory::countLabel(value) : QString::number(value)) + QLatin1String(spec.unit);
        } else if (spec.kind == Spec::Named) {
            row.kind = Row::Kind::Choice;
            row.value = m_options.value(id).isEmpty() ? QStringLiteral("None installed") : shownAs(spec, text(id));
        } else if (m_external.contains(id)) {
            row.value = m_external[id].value;
            row.on = m_external[id].on;
            if (id == "login")
                row.kind = Row::Kind::Toggle;
        }
        if (id == m_confirming)
            row.value = QStringLiteral("Press \u23CE again to clear");
        rows.append(row);
    }
    return rows;
}

QVariantList SettingsModel::rows() const
{
    static const char *const kinds[] = {"toggle", "choice", "action", "info"};
    QVariantList list;
    for (const Row &row : currentRows())
        list.append(QVariantMap{{"label", row.label}, {"kind", QLatin1String(kinds[int(row.kind)])},
                                {"value", row.value}, {"on", row.on}});
    return list;
}

bool SettingsModel::selectedIsChoice() const
{
    const QList<Row> rows = currentRows();
    return m_inRows && m_row < rows.size() && rows[m_row].kind == Row::Kind::Choice;
}

void SettingsModel::setRow(const QString &id, const QString &value, bool on)
{
    m_external.insert(id, {id, {}, Row::Kind::Action, value, on});
    emit changed();
}

void SettingsModel::setHidden(const QString &id, bool hidden)
{
    if (m_hidden.contains(id) == hidden)
        return;
    if (hidden)
        m_hidden.insert(id);
    else
        m_hidden.remove(id);
    emit changed();
}

void SettingsModel::setAgentRows(const QList<Row> &rows)
{
    m_agents = rows;
    emit changed();
}

void SettingsModel::openCategory(const QString &name)
{
    setCategory(int(categories().indexOf(name)));
    enter();
}

void SettingsModel::setCategory(int index)
{
    m_category = std::clamp(index, 0, int(categories().size()) - 1);
    m_row = 0;
    m_picking = false;
    m_confirming.clear();
    emit changed();
}

void SettingsModel::selectRow(int index)
{
    m_row = std::clamp(index, 0, std::max(0, int(currentRows().size()) - 1));
    m_picking = false;
    m_confirming.clear();
    emit changed();
}

void SettingsModel::enter()
{
    m_inRows = true;
    selectRow(0);
}

void SettingsModel::leave()
{
    m_inRows = false;
    selectRow(0);
}

void SettingsModel::activate()
{
    const QList<Row> rows = currentRows();
    if (!m_inRows || m_row >= rows.size())
        return;
    const Row row = rows[m_row];
    if (row.kind == Row::Kind::Choice) {
        m_picking = !m_picking;
    } else if (specFor(row.id) && specFor(row.id)->kind == Spec::Toggle) {
        m_config.set(row.id, row.on ? "false" : "true");
        emit configChanged(row.id);
    } else if (row.id == "clear-history" && m_confirming != row.id) {
        m_confirming = row.id;
    } else if (row.kind != Row::Kind::Info) {
        m_confirming.clear();
        emit triggered(row.id);
    }
    emit changed();
}

void SettingsModel::step(int delta)
{
    if (!m_picking || !selectedIsChoice())
        return;
    const QString key = currentRows()[m_row].id;
    const Spec *spec = specFor(key);
    QStringList options = m_options.value(key);
    for (const int option : spec->options)
        options.append(QString::number(option));
    const QString current = spec->kind == Spec::Named ? text(key) : QString::number(choice(key));
    const QString next = options.value(std::clamp(int(options.indexOf(current)) + delta, 0, std::max(0, int(options.size()) - 1)));
    if (next.isEmpty() || next == current)
        return;
    m_config.set(key, next);
    emit configChanged(key);
    emit changed();
}
