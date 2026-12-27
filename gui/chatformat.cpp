#include "chatformat.h"

#include <QClipboard>
#include <QGuiApplication>
#include <QRegularExpression>
#include <QSyntaxHighlighter>
#include <QTextDocument>

namespace {
// Color the underlying plain-text document, so selections and clipboard
// copies never contain markup and source text is never interpreted as HTML.
class CodeHighlight : public QSyntaxHighlighter {
    QString language;
    QRegularExpression tokens;

public:
    CodeHighlight(QTextDocument *document, const QString &lang)
        : QSyntaxHighlighter(document), language(lang.toLower()) {
        const bool hash = QStringList{"py", "python", "sh", "shell", "bash", "zsh",
                                      "ruby", "rb", "toml", "yaml", "yml"}.contains(language);
        const QString comment = hash ? "#.*" : language == "sql" ? "--.*" : "//.*";
        tokens.setPattern(QString(
            R"rx(("(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|`(?:[^`\\]|\\.)*`)|(%1)|)rx"
            R"((\b(?:0x[\da-fA-F]+|\d+(?:\.\d+)?|true|false|null|None|True|False)\b)|)"
            R"((\b(?:as|async|await|break|case|class|const|continue|def|do|else|enum|export|fn|for|from|func|function|if|impl|import|in|interface|let|match|mod|mut|new|of|pub|raise|return|self|static|struct|switch|throw|trait|try|type|use|var|while|with|yield)\b)|)"
            R"rx((\b[A-Za-z_]\w*(?=\s*\()))rx").arg(comment));
    }

    void highlightBlock(const QString &text) override {
        if (language == "diff" || language == "patch") {
            QTextCharFormat style;
            if (text.startsWith('+')) {
                style.setForeground(QColor("#92e6bf"));
                style.setBackground(QColor("#16372d"));
            } else if (text.startsWith('-')) {
                style.setForeground(QColor("#ffabb4"));
                style.setBackground(QColor("#402329"));
            } else if (text.startsWith("@@")) {
                style.setForeground(QColor("#94baff"));
            } else return;
            setFormat(0, text.size(), style);
            return;
        }
        if (language == "text" || language == "plaintext") return;
        static const QColor colors[] = {QColor("#a3dfbd"), QColor("#8494a7"), QColor("#ffca81"),
                                        QColor("#d8abfa"), QColor("#94baff")};
        auto matches = tokens.globalMatch(text);
        while (matches.hasNext()) {
            const auto match = matches.next();
            setFormat(match.capturedStart(), match.capturedLength(), colors[match.lastCapturedIndex() - 1]);
        }
    }
};
}

void ChatFormat::copy(const QString &text) const {
    QGuiApplication::clipboard()->setText(text);
}

void ChatFormat::highlight(QQuickTextDocument *document, const QString &language) const {
    if (document) new CodeHighlight(document->textDocument(), language);
}
