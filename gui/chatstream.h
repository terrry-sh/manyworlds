#pragma once

#include "connection.h"
#include <QJsonArray>
#include <QUrl>

// Keep the chat stream independent of workspace navigation. A separate
// request connection lets the editor retain drafts on rejected prompts.
class ChatStream : public QObject {
    Q_OBJECT
    Connection stream, prompts;
    int id = 0;
    bool pending = false;

public:
    ChatStream() {
        stream.received = [this](QJsonObject event) { Q_EMIT received(event); };
        prompts.received = [this](QJsonObject reply) {
            pending = false;
            Q_EMIT submitted(reply["error"].toString());
        };
        prompts.online = [this](bool up) {
            if (!up && pending) {
                pending = false;
                Q_EMIT submitted("Disconnected before prompt confirmation");
            }
        };
    }

    Q_INVOKABLE void attach(int boxId) {
        id = boxId;
        stream.start({{"op", "chat"}, {"id", id}});
        prompts.start();
    }

    Q_INVOKABLE QUrl folderUrl(const QString &path) const { return QUrl::fromLocalFile(path); }
    Q_INVOKABLE QString localPath(const QUrl &url) const { return url.toLocalFile(); }

    Q_INVOKABLE void prompt(const QString &text, const QStringList &files) {
        QJsonObject request{{"v", 1}, {"op", "prompt"}, {"id", id}, {"text", text},
                            {"files", QJsonArray::fromStringList(files)}};
        if (QJsonDocument(request).toJson(QJsonDocument::Compact).size() >= 65536) {
            Q_EMIT submitted("Prompt exceeds 64 KiB. Send a shorter message.");
            return;
        }
        pending = prompts.send(request);
        if (!pending) Q_EMIT submitted("Disconnected from mw serve");
    }

Q_SIGNALS:
    void received(QJsonObject event);
    void submitted(QString error);
};
