#include "settingsmodel.h"

#include <algorithm>

namespace {

struct Spec
{
    const char *category;
    const char *id;
    const char *label;
    enum { Toggle, Choice, Action, Info } kind;
    int fallback = 0;
    QList<int> options = {};
    const char *unit = "";
};

const QList<Spec> &specs()
{
    static const QList<Spec> all{
        {"Notifications", "STACKNUDGE_BANNER", "Notifications", Spec::Toggle, 1},
        {"Notifications", "STACKNUDGE_MUTE_WHEN_FOCUSED", "Mute when focused", Spec::Toggle, 1},
        {"Notifications", "mute", "Mute everything", Spec::Action},
        {"Notifications", "STACKNUDGE_MUTE_DURATION_MIN", "Mute for", Spec::Choice, 30, {15, 30, 60, 120}, " min"},
        // Nothing past 5: an agent takes a prompt back after nine minutes.
        {"Notifications", "STACKNUDGE_REMIND_MIN", "Remind unanswered", Spec::Choice, 2, {0, 1, 2, 5}, " min"},
        {"Notifications", "STACKNUDGE_STALLED_MIN", "Flag stalled after", Spec::Choice, 0, {0, 10, 20, 30, 60}, " min"},
        {"Agents", "agents", "", Spec::Info},
        {"Usage", "STACKNUDGE_QUOTA_TRACKING", "Quota tracking", Spec::Toggle, 1},
        {"Usage", "STACKNUDGE_QUOTA_ALERTS", "Quota alerts", Spec::Toggle, 1},
        {"Usage", "STACKNUDGE_QUOTA_THRESHOLD", "Alert at", Spec::Choice, 80, {50, 70, 80, 90, 95}, "%"},
        {"Usage", "STACKNUDGE_USAGE_POLL_MIN", "Check every", Spec::Choice, 5, {1, 2, 5, 10, 15, 30}, " min"},
        {"Usage", "STACKNUDGE_CONTEXT_ALERT_THRESHOLD", "Context alert at", Spec::Choice, 0,
         {0, 100, 150, 175, 200, 300, 500, 750}, "K tokens"},
        {"Usage", "STACKNUDGE_QUOTA_SHOW_REMAINING", "Show what's left", Spec::Toggle, 0},
        {"Panel", "hotkey", "Shortcut", Spec::Action},
        {"Panel", "login", "Start at login", Spec::Action},
        {"Panel", "STACKNUDGE_KEEP_OPEN_WHEN_EMPTY", "Keep open when empty", Spec::Toggle, 0},
        {"Events", "STACKNUDGE_EVENTS_PER_SESSION", "Events per session", Spec::Choice, 5, {3, 5, 10, 20, 50}},
        {"Events", "STACKNUDGE_EVENT_HISTORY", "Keep a history", Spec::Toggle, 1},
        {"Events", "clear-history", "Clear history", Spec::Action},
        {"Integrations", "STACKNUDGE_GITHUB", "Pull requests in Outcomes", Spec::Toggle, 0},
        {"Integrations", "STACKNUDGE_GITHUB_ACTIVITY", "GitHub activity and PRs tab", Spec::Toggle, 0},
        {"Integrations", "STACKNUDGE_GITHUB_TEAM_REVIEWS", "Reviews asked of your teams", Spec::Toggle, 1},
        {"Integrations", "STACKNUDGE_HIDE_SHIPPED", "Hide what has shipped in Outcomes", Spec::Toggle, 0},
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
        Row row{id, QLatin1String(spec.label), Row::Kind::Action, {}, false};
        if (spec.kind == Spec::Toggle) {
            row.kind = Row::Kind::Toggle;
            row.on = flag(id);
        } else if (spec.kind == Spec::Choice) {
            row.kind = Row::Kind::Choice;
            const int value = choice(id);
            row.value = value == 0 ? QStringLiteral("Off") : QString::number(value) + QLatin1String(spec.unit);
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
    const QList<int> options = specFor(key)->options;
    const int next = std::clamp(int(options.indexOf(choice(key))) + delta, 0, int(options.size()) - 1);
    if (options[next] == choice(key))
        return;
    m_config.set(key, QString::number(options[next]));
    emit configChanged(key);
    emit changed();
}
