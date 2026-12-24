#pragma once

#include "connection.h"
#include <QCache>
#include <QQuickItem>
#include <QStaticText>
#include <ghostty/vt.h>

class Terminal : public QQuickItem {
    Q_OBJECT
    Q_PROPERTY(bool live READ isLive WRITE setLive NOTIFY liveChanged)
    Q_PROPERTY(QString notice READ notice NOTIFY noticeChanged)
    Q_PROPERTY(QRect caret READ caret NOTIFY caretChanged)
    Q_PROPERTY(bool hollow READ hollow NOTIFY caretChanged)

    int id = 0;
    Connection stream;
    GhosttyTerminal vt = nullptr;
    GhosttyRenderState render = nullptr;
    GhosttyRenderStateRowIterator rows = nullptr;
    GhosttyRenderStateRowCells cells = nullptr;
    GhosttyKeyEncoder encoder = nullptr;
    QTimer fitTimer;
    QFont font;
    int cellWidth, cellHeight;
    QCache<QString, QStaticText> glyphs{1024};
    QVector<QImage> lines;
    QColor background;
    qreal scaleFactor = 0;
    bool full = true;
    QRect cursorRect;
    bool cursorHollow = false;
    int anchor = -1, end = -1, columns = 0;
    QPoint press;
    QVector<QString> screen;
    bool live = false;
    QString error = "Connecting…";
    QByteArray pendingPaste;

    void setNotice(const QString &message);
    void redraw();
    void receive(const QJsonObject &message);
    void send(const QByteArray &bytes);
    void copy();
    void paste();
    int position(QPoint point) const;
    void encode(QKeyEvent *event);
    void updatePolish() override;
    void drawRow(int y, const GhosttyRenderStateColors &colors);
    QSGNode *updatePaintNode(QSGNode *, UpdatePaintNodeData *) override;
    void geometryChange(const QRectF &next, const QRectF &previous) override;
    void wheelEvent(QWheelEvent *) override;
    void mousePressEvent(QMouseEvent *) override;
    void mouseMoveEvent(QMouseEvent *) override;
    void inputMethodEvent(QInputMethodEvent *) override;
    bool event(QEvent *) override;

public:
    explicit Terminal(QQuickItem *parent = nullptr);
    ~Terminal() override;
    Q_INVOKABLE void attach(int boxId);
    Q_INVOKABLE void confirmPaste(bool accepted);
    QString notice() const { return error; }
    QRect caret() const { return cursorRect; }
    bool hollow() const { return cursorHollow; }
    bool isLive() const { return live; }
    void setLive(bool running);

Q_SIGNALS:
    void command(QJsonObject request);
    void pasteRequested();
    void liveChanged();
    void noticeChanged();
    void caretChanged();
};
