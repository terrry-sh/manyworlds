import QtQuick
import Manyworlds 1.0

Column {
    id: reply
    required property string source
    spacing: 8

    // Keep completed blocks alive while the final block streams. An unfinished
    // fence is code already; its closing marker may arrive in a later chunk.
    ListModel { id: blocks }
    onSourceChanged: Qt.callLater(render)
    function render() {
        let index = 0
        function add(language, value) {
            const code = language !== null
            if (!code) value = value.trim()
            if (!code && !value) return
            const next = { code: code, language: language || "", value: value }
            const previous = blocks.get(index)
            if (previous && previous.language !== next.language) {
                // A streamed language tag may still be incomplete. Recreate
                // this code document so its highlighter uses the final tag.
                blocks.remove(index, blocks.count - index)
                blocks.append(next)
            } else if (!previous || previous.value !== value || previous.code !== code) {
                blocks.set(index, next)
            }
            index++
        }
        const markers = /^ {0,3}(`{3,}|~{3,})([^\n]*)(?:\n|$)/gm
        let start = 0, fence = "", language = null, match
        while ((match = markers.exec(source)) !== null) {
            if (fence) {
                if (!match[1].startsWith(fence) || match[2].trim()) continue
                add(language, source.slice(start, match.index))
                fence = ""
                language = null
            } else {
                if (match[1][0] === "`" && match[2].includes("`")) continue
                add(null, source.slice(start, match.index))
                fence = match[1]
                language = match[2].trim().split(/\s+/)[0]
            }
            start = markers.lastIndex
        }
        add(language, source.slice(start))
        if (blocks.count > index) blocks.remove(index, blocks.count - index)
    }

    Repeater {
        model: blocks
        delegate: Loader {
            id: part
            required property bool code
            required property string language
            required property string value
            width: reply.width
            sourceComponent: code ? snippet : prose
            Component {
                id: snippet
                ChatCode {
                    source: part.value
                    language: part.language
                }
            }
            Component {
                id: prose
                TextEdit {
                    // Keep HTML and image embeds inert in agent-supplied prose.
                    text: part.value.replace(/!+\[/g, "[").replace(/</g, "&lt;")
                    textFormat: TextEdit.MarkdownText
                    color: Theme.ink
                    font.pixelSize: 14
                    readOnly: true
                    selectByMouse: true
                    wrapMode: TextEdit.Wrap
                    onLinkActivated: link => {
                        if (/^https?:\/\//i.test(link)) Qt.openUrlExternally(link)
                    }
                }
            }
        }
    }
}
