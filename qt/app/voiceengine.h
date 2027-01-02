#pragma once

#include <QElapsedTimer>
#include <QJsonObject>
#include <QLocalSocket>
#include <QObject>
#include <QProcess>
#include <QTimer>

// stackvox's voices, from its own program in a folder of its own: it isn't part
// of StackNudge or its installer, and without it there are only the system's voices.
// It's started when there's something to say, and exits when this does.
class VoiceEngine : public QObject
{
    Q_OBJECT

public:
    enum class State { Stopped, Loading, Ready, Missing, Downloading, Failed };
    struct Line
    {
        QString text;
        QString voice;
        double speed;
        bool normalize;         // read file names, versions and units as a person would
    };

    explicit VoiceEngine(const QString &folder, QObject *parent = nullptr);
    ~VoiceEngine() override;

    bool isInstalled() const;
    bool hasModel() const;
    State state() const { return m_state; }
    int percent() const { return m_percent; }
    QString problem() const { return m_problem; }

    // Said after anything already being said.
    void speak(const Line &line);
    void stop();
    // Fetches what's missing or damaged. Only ever when asked to.
    void download();
    void cancelDownload();

signals:
    void changed();
    // It won't be said, so something else should say it.
    void refused(const VoiceEngine::Line &line);

private:
    struct Message
    {
        QJsonObject json;
        bool isLine = false;
        Line line;
        QElapsedTimer age;
    };

    void post(const QJsonObject &json);
    void send();
    void answered(const QByteArray &reply);
    void unanswered();
    void done();
    void readStatus(const QJsonObject &status);
    void start();
    void ended(const QString &problem);
    void setState(State state, const QString &problem = {}, int percent = 0);

    QString m_folder;
    QString m_pipe;
    QProcess m_process;
    QList<Message> m_queue;     // the first is the one being sent
    QLocalSocket *m_socket = nullptr;
    QList<Line> m_accepted;     // which can still fail
    int m_failures = 0;
    QTimer m_retry;
    QTimer m_poll;
    QTimer m_timeout;
    State m_state = State::Stopped;
    int m_percent = 0;
    QString m_problem;
    QString m_lastError;
};
