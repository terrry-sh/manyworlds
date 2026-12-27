#pragma once

#include "connection.h"
#include <QAbstractListModel>
#include <QJsonArray>

// Rows are the boxes in the selected window. Sidebar metadata covers all
// windows without opening terminal streams for inactive ones.
class Workspace : public QAbstractListModel {
    Q_OBJECT
    Q_PROPERTY(QVariantList windows READ windows NOTIFY navigationChanged)
    Q_PROPERTY(QVariantList attention READ attention NOTIFY navigationChanged)
    Q_PROPERTY(QVariantList tiles READ tiles NOTIFY tilesChanged)
    Q_PROPERTY(QString session READ session NOTIFY navigationChanged)
    Q_PROPERTY(QString windowName READ windowName NOTIFY navigationChanged)
    Q_PROPERTY(bool online READ online NOTIFY onlineChanged)

public:
    void start();
    int rowCount(const QModelIndex &parent = {}) const override;
    QHash<int, QByteArray> roleNames() const override;
    QVariant data(const QModelIndex &index, int role) const override;

    QVariantList windows() const { return groups; }
    QVariantList attention() const { return waiting; }
    QVariantList tiles() const { return placements; }
    QString session() const { return current.first; }
    QString windowName() const { return current.second; }
    bool online() const { return watching && connected; }

    Q_INVOKABLE void selectBox(int id);
    Q_INVOKABLE void create(QString session, QString window, QString cwd = {});
    Q_INVOKABLE void startChat(const QString &command, const QString &cwd);
    Q_INVOKABLE QString currentPath() const { return QDir::currentPath(); }
    Q_INVOKABLE void browse(QString cwd);
    Q_INVOKABLE QString displayPath(const QString &path) const;
    Q_INVOKABLE void send(const QJsonObject &command);

Q_SIGNALS:
    void navigationChanged();
    void tilesChanged();
    void onlineChanged();
    void focusRequested(int id);
    void error(QString message);

private:
    void refresh();
    void syncRows(const QList<QJsonObject> &next);

    Connection commands, watch;
    bool watching = false, connected = false;
    int pendingId = 0;
    QPair<QString, QString> current;
    QJsonArray all;
    QList<QJsonObject> visible;
    QVariantList groups, waiting, placements;
};
