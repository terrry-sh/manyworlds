#include "terminal.h"

#include <QGuiApplication>
#include <QClipboard>
#include <QFontDatabase>
#include <QKeyEvent>
#include <QPainter>
#include <QQuickWindow>
#include <QSGSimpleRectNode>
#include <QSGSimpleTextureNode>

namespace {
constexpr int pad = 10;

QColor color(GhosttyColorRgb c) { return QColor(c.r, c.g, c.b); }

class RowNode : public QSGSimpleTextureNode {
public:
    qint64 key = 0;
};

GhosttyKey keyFor(int key) {
    if (key >= Qt::Key_A && key <= Qt::Key_Z) return GhosttyKey(GHOSTTY_KEY_A + key - Qt::Key_A);
    if (key >= Qt::Key_0 && key <= Qt::Key_9) return GhosttyKey(GHOSTTY_KEY_DIGIT_0 + key - Qt::Key_0);
    if (key >= Qt::Key_F1 && key <= Qt::Key_F24) return GhosttyKey(GHOSTTY_KEY_F1 + key - Qt::Key_F1);
    switch (key) {
    case Qt::Key_Left: return GHOSTTY_KEY_ARROW_LEFT;
    case Qt::Key_Right: return GHOSTTY_KEY_ARROW_RIGHT;
    case Qt::Key_Up: return GHOSTTY_KEY_ARROW_UP;
    case Qt::Key_Down: return GHOSTTY_KEY_ARROW_DOWN;
    case Qt::Key_Home: return GHOSTTY_KEY_HOME;
    case Qt::Key_End: return GHOSTTY_KEY_END;
    case Qt::Key_PageUp: return GHOSTTY_KEY_PAGE_UP;
    case Qt::Key_PageDown: return GHOSTTY_KEY_PAGE_DOWN;
    case Qt::Key_Insert: return GHOSTTY_KEY_INSERT;
    case Qt::Key_Delete: return GHOSTTY_KEY_DELETE;
    case Qt::Key_Return:
    case Qt::Key_Enter: return GHOSTTY_KEY_ENTER;
    case Qt::Key_Tab:
    case Qt::Key_Backtab: return GHOSTTY_KEY_TAB;
    case Qt::Key_Backspace: return GHOSTTY_KEY_BACKSPACE;
    case Qt::Key_Escape: return GHOSTTY_KEY_ESCAPE;
    case Qt::Key_Space: return GHOSTTY_KEY_SPACE;
    case Qt::Key_BracketLeft: return GHOSTTY_KEY_BRACKET_LEFT;
    case Qt::Key_BracketRight: return GHOSTTY_KEY_BRACKET_RIGHT;
    case Qt::Key_Backslash: return GHOSTTY_KEY_BACKSLASH;
    case Qt::Key_Minus: return GHOSTTY_KEY_MINUS;
    case Qt::Key_Slash: return GHOSTTY_KEY_SLASH;
    default: return GHOSTTY_KEY_UNIDENTIFIED;
    }
}
}

Terminal::Terminal(QQuickItem *parent) : QQuickItem(parent) {
    setFlag(ItemHasContents);
    setFlag(ItemAcceptsInputMethod);
    setAcceptedMouseButtons(Qt::LeftButton | Qt::RightButton);
    setClip(true);
    setCursor(Qt::IBeamCursor);
    font = QFontDatabase::systemFont(QFontDatabase::FixedFont);
    font.setStyleHint(QFont::Monospace);
#ifdef Q_OS_MACOS
    font.setPixelSize(13);
    font.setStyleStrategy(QFont::NoSubpixelAntialias);
    constexpr int lineGap = 1;
#else
    font.setPixelSize(15);
    constexpr int lineGap = 2;
#endif
    QFontMetrics metrics(font);
    cellWidth = metrics.horizontalAdvance('M');
    cellHeight = metrics.height() + lineGap;
    if (ghostty_render_state_new(nullptr, &render) != GHOSTTY_SUCCESS ||
        ghostty_render_state_row_iterator_new(nullptr, &rows) != GHOSTTY_SUCCESS ||
        ghostty_render_state_row_cells_new(nullptr, &cells) != GHOSTTY_SUCCESS ||
        ghostty_key_encoder_new(nullptr, &encoder) != GHOSTTY_SUCCESS)
        qFatal("Could not initialize libghostty-vt");

    fitTimer.setSingleShot(true);
    connect(&fitTimer, &QTimer::timeout, this, [this] {
        if (!live || !vt || !error.isEmpty() || !isVisible() || width() < 1 || height() < 1) return;
        Q_EMIT command({{"op", "resize"}, {"id", id},
                        {"cols", qBound(2, int(width() - pad * 2) / cellWidth, 500)},
                        {"rows", qBound(1, int(height() - pad * 2) / cellHeight, 300)}});
    });
    connect(this, &QQuickItem::visibleChanged, this, [this] {
        if (isVisible()) {
            fitTimer.start(40);
            redraw();
        }
    });
    stream.received = [this](auto message) { receive(message); };
    stream.online = [this](bool online) {
        if (!online) setNotice("Reconnecting…");
    };
}

void Terminal::attach(int boxId) {
    if (id || !boxId) return;
    id = boxId;
    stream.start({{"op", "attach"}, {"id", id}});
}

Terminal::~Terminal() {
    ghostty_key_encoder_free(encoder);
    ghostty_render_state_row_cells_free(cells);
    ghostty_render_state_row_iterator_free(rows);
    ghostty_render_state_free(render);
    if (vt) ghostty_terminal_free(vt);
}

void Terminal::setLive(bool running) {
    if (running == live) return;
    if (running) fitTimer.start(40);
    live = running;
    Q_EMIT liveChanged();
}

void Terminal::setNotice(const QString &message) {
    error = message;
    Q_EMIT noticeChanged();
}

void Terminal::redraw() {
    full = true;
    polish();
}

void Terminal::receive(const QJsonObject &message) {
    auto event = message["event"].toString();
    auto data = QByteArray::fromBase64(message["data"].toString().toLatin1());
    const auto *bytes = reinterpret_cast<const uint8_t *>(data.constData());
    if (event == "snapshot") {
        GhosttySnapshotDecoder decoder = nullptr;
        GhosttyTerminal next = nullptr;
        if (ghostty_snapshot_decoder_new_buf(nullptr, &decoder, bytes, data.size()) == GHOSTTY_SUCCESS) {
            ghostty_snapshot_decoder_decode(decoder, &next);
            ghostty_snapshot_decoder_free(decoder);
        }
        if (!next) {
            setNotice("Could not restore the libghostty snapshot");
        } else {
            if (vt) ghostty_terminal_free(vt);
            vt = next;
            setNotice({});
            full = true;
            anchor = -1;
            fitTimer.start(40);
        }
    } else if (event == "output" && vt) {
        ghostty_terminal_vt_write(vt, bytes, data.size());
    } else if (event == "resize" && vt) {
        anchor = -1;
        ghostty_terminal_resize(vt, message["cols"].toInt(), message["rows"].toInt(), 0, 0);
    } else if (message.contains("error")) {
        setNotice(message["error"].toString());
    }
    if (isVisible()) polish();
}

// Coalesce PTY reads into one frame. Ghostty and input stay on the GUI
// thread; the scene graph sees only completed row images during sync.
void Terminal::updatePolish() {
    if (!vt || !window() || !error.isEmpty()) return;
    if (ghostty_render_state_update(render, vt) != GHOSTTY_SUCCESS) return;
    uint16_t cols = 0, count = 0;
    GhosttyRenderStateDirty dirty{};
    ghostty_render_state_get(render, GHOSTTY_RENDER_STATE_DATA_COLS, &cols);
    ghostty_render_state_get(render, GHOSTTY_RENDER_STATE_DATA_ROWS, &count);
    ghostty_render_state_get(render, GHOSTTY_RENDER_STATE_DATA_DIRTY, &dirty);
    GhosttyRenderStateCursor cursor = GHOSTTY_INIT_SIZED(GhosttyRenderStateCursor);
    GhosttyRenderStateColors colors = GHOSTTY_INIT_SIZED(GhosttyRenderStateColors);
    ghostty_render_state_get(render, GHOSTTY_RENDER_STATE_DATA_CURSOR, &cursor);
    ghostty_render_state_get(render, GHOSTTY_RENDER_STATE_DATA_COLORS, &colors);
    ghostty_render_state_get(render, GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &rows);
    const qreal scale = window()->effectiveDevicePixelRatio();
    full |= dirty == GHOSTTY_RENDER_STATE_DIRTY_FULL || columns != cols || lines.size() != count ||
            scaleFactor != scale || background != color(colors.background);
    scaleFactor = scale;
    background = color(colors.background);
    columns = cols;
    screen.resize(cols * count);
    lines.resize(count);
    int y = 0;
    while (ghostty_render_state_row_iterator_next(rows)) {
        bool changed = false;
        ghostty_render_state_row_get(rows, GHOSTTY_RENDER_STATE_ROW_DATA_DIRTY, &changed);
        if (full || changed) drawRow(y, colors);
        ++y;
    }
    full = false;
    ghostty_render_state_clean(render);
    QRect rect;
    if (cursor.visible && cursor.viewport_has_value) {
        rect = QRect(pad + cursor.viewport_x * cellWidth, pad + cursor.viewport_y * cellHeight,
                     cellWidth, cellHeight);
        if (cursor.visual_style == GHOSTTY_CURSOR_STYLE_BAR) rect.setWidth(2);
        if (cursor.visual_style == GHOSTTY_CURSOR_STYLE_UNDERLINE) rect.setTop(rect.bottom() - 1);
    }
    bool hollow = cursor.visual_style == GHOSTTY_CURSOR_STYLE_BLOCK_HOLLOW;
    if (cursorRect != rect || cursorHollow != hollow) {
        cursorRect = rect;
        cursorHollow = hollow;
        Q_EMIT caretChanged();
    }
    update();
}

void Terminal::drawRow(int y, const GhosttyRenderStateColors &colors) {
    const QSize pixels(qCeil(columns * cellWidth * scaleFactor), qCeil(cellHeight * scaleFactor));
    auto &image = lines[y];
    if (image.size() != pixels) image = QImage(pixels, QImage::Format_RGB32);
    image.setDevicePixelRatio(scaleFactor);
    image.fill(background);
    QPainter painter(&image);
    ghostty_render_state_row_get(rows, GHOSTTY_RENDER_STATE_ROW_DATA_CELLS, &cells);
    int x = 0;
    while (ghostty_render_state_row_cells_next(cells)) {
        const int index = y * columns + x;
        QRect cell(x++ * cellWidth, 0, cellWidth, cellHeight);
        GhosttyStyle style{};
        GhosttyColorRgb fg = colors.foreground, bg = colors.background;
        ghostty_render_state_row_cells_get(cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_STYLE, &style);
        ghostty_render_state_row_cells_get(cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_FG_COLOR, &fg);
        ghostty_render_state_row_cells_get(cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_BG_COLOR, &bg);
        QColor ink = color(fg), paper = color(bg);
        if (style.flags & GHOSTTY_STYLE_FLAG_INVERSE) std::swap(ink, paper);
        if (style.flags & GHOSTTY_STYLE_FLAG_FAINT) ink.setAlpha(150);
        if (anchor >= 0 && index >= qMin(anchor, end) && index <= qMax(anchor, end))
            paper = QColor("#34517d");
        if (paper != background) painter.fillRect(cell, paper);
        uint8_t utf8[256];
        GhosttyBuffer buf{utf8, sizeof(utf8), 0};
        auto result = ghostty_render_state_row_cells_get(cells,
            GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_UTF8, &buf);
        if (result != GHOSTTY_SUCCESS || !buf.len || (style.flags & GHOSTTY_STYLE_FLAG_INVISIBLE)) {
            screen[index] = " ";
            continue;
        }
        const QString text = QString::fromUtf8(reinterpret_cast<char *>(utf8), buf.len);
        screen[index] = text;
        QFont face = font;
        face.setBold(style.flags & GHOSTTY_STYLE_FLAG_BOLD);
        face.setItalic(style.flags & GHOSTTY_STYLE_FLAG_ITALIC);
        face.setUnderline(GHOSTTY_STYLE_UNDERLINE(style));
        face.setStrikeOut(style.flags & GHOSTTY_STYLE_FLAG_STRIKETHROUGH);
        painter.setFont(face);
        painter.setPen(ink);
        const QString key = QChar(ushort(style.flags)) + text;
        auto *glyph = glyphs.object(key);
        if (!glyph) {
            glyph = new QStaticText(text);
            glyph->setTextFormat(Qt::PlainText);
            glyph->prepare({}, face);
            glyphs.insert(key, glyph);
        }
        painter.drawStaticText(cell.left(), 1, *glyph);
    }
}

QSGNode *Terminal::updatePaintNode(QSGNode *old, UpdatePaintNodeData *) {
    auto *root = static_cast<QSGSimpleRectNode *>(old);
    if (!root) root = new QSGSimpleRectNode;
    root->setRect(boundingRect());
    root->setColor(background.isValid() ? background : QColor("#10141c"));
    while (root->childCount() > lines.size()) delete root->lastChild();
    auto *node = static_cast<RowNode *>(root->firstChild());
    int y = pad;
    for (const auto &image : std::as_const(lines)) {
        if (!node) {
            node = new RowNode;
            node->setOwnsTexture(true);
        }
        if (node->key != image.cacheKey()) {
            node->setTexture(window()->createTextureFromImage(image));
            node->setRect(pad, y, columns * cellWidth, cellHeight);
            node->key = image.cacheKey();
        }
        // The software scene graph reads the texture immediately on insertion.
        if (!node->parent()) root->appendChildNode(node);
        node = static_cast<RowNode *>(node->nextSibling());
        y += cellHeight;
    }
    return root;
}

void Terminal::geometryChange(const QRectF &next, const QRectF &previous) {
    QQuickItem::geometryChange(next, previous);
    if (next.size() != previous.size()) {
        fitTimer.start(40);
        update();
    }
}

void Terminal::wheelEvent(QWheelEvent *event) {
    if (!vt) return;
    GhosttyTerminalScrollViewport scroll{};
    scroll.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_DELTA;
    scroll.value.delta = -event->angleDelta().y() / 30;
    ghostty_terminal_scroll_viewport(vt, scroll);
    anchor = -1;
    redraw();
}

int Terminal::position(QPoint point) const {
    if (!columns || screen.isEmpty()) return -1;
    int x = qBound(0, (point.x() - pad) / cellWidth, columns - 1);
    int y = qBound(0, (point.y() - pad) / cellHeight, int(screen.size() / columns) - 1);
    return y * columns + x;
}

void Terminal::mousePressEvent(QMouseEvent *event) {
    forceActiveFocus(Qt::MouseFocusReason);
    anchor = -1;
    press = event->pos();
    if (event->button() == Qt::RightButton) paste();
    redraw();
}

void Terminal::mouseMoveEvent(QMouseEvent *event) {
    if (event->buttons() & Qt::LeftButton) {
        if (anchor < 0) anchor = position(press);
        end = position(event->pos());
        redraw();
    }
}

void Terminal::copy() {
    if (anchor < 0 || !columns) return;
    QString text;
    for (int i = qMin(anchor, end); i <= qMax(anchor, end) && i < screen.size(); ++i) {
        if (i > qMin(anchor, end) && i % columns == 0) {
            while (text.endsWith(' ')) text.chop(1);
            text += '\n';
        }
        text += screen[i];
    }
    QGuiApplication::clipboard()->setText(text);
}

void Terminal::paste() {
    if (!vt || !live) return;
    auto data = QGuiApplication::clipboard()->text().toUtf8();
    GhosttyTerminalModeConfig bracketed{GHOSTTY_MODE_BRACKETED_PASTE, false};
    ghostty_terminal_get(vt, GHOSTTY_TERMINAL_DATA_MODE, &bracketed);
    if (bracketed.value && !data.contains('\x1b')) data = "\x1b[200~" + data + "\x1b[201~";
    else if (!ghostty_paste_is_safe(data.constData(), data.size())) {
        pendingPaste = data;
        Q_EMIT pasteRequested();
        return;
    }
    send(data);
}

void Terminal::confirmPaste(bool accepted) {
    if (accepted) send(pendingPaste);
    pendingPaste.clear();
}

void Terminal::send(const QByteArray &data) {
    if (!vt || !live || data.isEmpty() || !error.isEmpty()) return;
    if (anchor >= 0) full = true;
    anchor = -1;
    ghostty_terminal_scroll_viewport(vt, {GHOSTTY_TERMINAL_SCROLL_VIEWPORT_BOTTOM, {}});
    for (qsizetype i = 0; i < data.size(); i += 32768) {
        Q_EMIT command({{"op", "input"}, {"id", id},
                        {"data", QString::fromLatin1(data.mid(i, 32768).toBase64())}});
    }
    polish();
}

void Terminal::encode(QKeyEvent *event) {
    if (!vt) return;
    GhosttyKeyEvent key = nullptr;
    if (ghostty_key_event_new(nullptr, &key) != GHOSTTY_SUCCESS) return;
    const auto mods = event->modifiers();
    GhosttyMods flags = 0;
    if (mods & Qt::ShiftModifier) flags |= GHOSTTY_MODS_SHIFT;
    if (mods & Qt::AltModifier) flags |= GHOSTTY_MODS_ALT;
#ifdef Q_OS_MACOS
    // Qt maps Command to ControlModifier and physical Control to MetaModifier.
    if (mods & Qt::MetaModifier) flags |= GHOSTTY_MODS_CTRL;
    if (mods & Qt::ControlModifier) flags |= GHOSTTY_MODS_SUPER;
#else
    if (mods & Qt::ControlModifier) flags |= GHOSTTY_MODS_CTRL;
    if (mods & Qt::MetaModifier) flags |= GHOSTTY_MODS_SUPER;
#endif
    ghostty_key_encoder_set_from_terminal(encoder, vt);
    ghostty_key_event_set_key(key, keyFor(event->key()));
    ghostty_key_event_set_mods(key, flags);
    ghostty_key_event_set_action(key, event->type() == QEvent::KeyRelease ? GHOSTTY_KEY_ACTION_RELEASE :
        event->isAutoRepeat() ? GHOSTTY_KEY_ACTION_REPEAT : GHOSTTY_KEY_ACTION_PRESS);
    if (event->key() >= 32 && event->key() < 127)
        ghostty_key_event_set_unshifted_codepoint(key, QChar(event->key()).toLower().unicode());
    auto text = event->text().toUtf8();
    if (!text.isEmpty() && uint8_t(text[0]) >= 32 && text[0] != 127)
        ghostty_key_event_set_utf8(key, {reinterpret_cast<const uint8_t *>(text.constData()), size_t(text.size())});
    uint8_t bytes[512];
    size_t n = 0;
    if (ghostty_key_encoder_encode(encoder, key, bytes, sizeof(bytes), &n) == GHOSTTY_SUCCESS && n)
        send(QByteArray(reinterpret_cast<const char *>(bytes), n));
    ghostty_key_event_free(key);
}

void Terminal::inputMethodEvent(QInputMethodEvent *event) { send(event->commitString().toUtf8()); }

bool Terminal::event(QEvent *event) {
    if (event->type() == QEvent::KeyPress || event->type() == QEvent::KeyRelease) {
        auto *key = static_cast<QKeyEvent *>(event);
#ifdef Q_OS_MACOS
        const auto clipboardMods = Qt::ControlModifier;
#else
        const auto clipboardMods = Qt::ControlModifier | Qt::ShiftModifier;
#endif
        if (key->modifiers() == clipboardMods &&
            (key->key() == Qt::Key_C || key->key() == Qt::Key_V)) {
            if (event->type() == QEvent::KeyPress) key->key() == Qt::Key_C ? copy() : paste();
        } else encode(key);
        return true; // In particular, Tab belongs to the PTY.
    }
    return QQuickItem::event(event);
}
