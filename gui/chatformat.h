#pragma once

#include <QQuickTextDocument>

class ChatFormat : public QObject {
    Q_OBJECT
public:
    Q_INVOKABLE void copy(const QString &text) const;
    Q_INVOKABLE void highlight(QQuickTextDocument *document, const QString &language) const;
};
