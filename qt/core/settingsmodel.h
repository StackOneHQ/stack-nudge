#pragma once

#include "config.h"

#include <QObject>
#include <QSet>
#include <QStringList>
#include <QVariant>

// The Settings page: categories down the left, the chosen one's rows on the
// right, and which of them the keyboard is on. Changing a value writes the
// config; everything a row does beyond that is left to `triggered`.
class SettingsModel : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QStringList categories READ categories CONSTANT)
    Q_PROPERTY(int category READ category NOTIFY changed)
    Q_PROPERTY(QVariantList rows READ rows NOTIFY changed)
    Q_PROPERTY(int row READ row NOTIFY changed)
    Q_PROPERTY(bool inRows READ inRows NOTIFY changed)
    Q_PROPERTY(bool picking READ isPicking NOTIFY changed)

public:
    struct Row
    {
        enum class Kind { Toggle, Choice, Action, Info };
        QString id;             // the config key, for a toggle or a choice
        QString label;
        Kind kind = Kind::Info;
        QString value;
        bool on = false;
    };

    explicit SettingsModel(Config &config, QObject *parent = nullptr);

    QStringList categories() const;
    int category() const { return m_category; }
    int row() const { return m_row; }
    bool inRows() const { return m_inRows; }
    bool isPicking() const { return m_picking; }
    QVariantList rows() const;
    QList<Row> currentRows() const;
    bool selectedIsChoice() const;

    // Rows whose state lives outside the config.
    void setRow(const QString &id, const QString &value, bool on = false);
    QString value(const QString &id) const { return m_external.value(id).value; }
    // For one that does nothing on this computer.
    void setHidden(const QString &id, bool hidden);
    void setAgentRows(const QList<Row> &rows);

    void openCategory(const QString &name);
    void setCategory(int index);
    void moveCategory(int delta) { setCategory(m_category + delta); }
    void moveRow(int delta) { selectRow(m_row + delta); }
    void selectRow(int index);
    void enter();
    void leave();
    void activate();
    void step(int delta);

    bool flag(const QString &key) const;
    int choice(const QString &key) const;
    // A choice by name. What there is to choose from depends on the computer.
    QString text(const QString &key) const;
    QStringList options(const QString &key) const { return m_options.value(key); }
    void setOptions(const QString &key, const QStringList &options);

signals:
    void changed();
    void configChanged(const QString &key);
    void triggered(const QString &id);

private:
    Config &m_config;
    QHash<QString, Row> m_external;
    QSet<QString> m_hidden;
    QList<Row> m_agents;
    QHash<QString, QStringList> m_options;
    int m_category = 0;
    int m_row = 0;
    bool m_inRows = false;
    bool m_picking = false;
    // An action that can't be undone, waiting for a second press.
    QString m_confirming;
};
