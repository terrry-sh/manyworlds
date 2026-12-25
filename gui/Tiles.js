.pragma library

// Compute geometry separately from the delegates. Splits and zoom never
// reparent or recreate a running terminal, file reader or question editor.
const gap = 7

function tree(tiles) {
    const columns = {}
    for (const tile of tiles) {
        let node = columns[tile.column] || (columns[tile.column] = { key: String(tile.column) })
        for (const side of tile.path) {
            node.down = side === "t" || side === "b"
            const child = side === "l" || side === "t" ? "first" : "second"
            if (!node[child]) node[child] = { key: node.key + side }
            node = node[child]
        }
        node.id = tile.id
    }
    const roots = Object.keys(columns).sort((a, b) => Number(a) - Number(b)).map(k => columns[k])
    // Existing windows without directional splits have equal-width columns.
    let root = roots.pop()
    let count = 1
    while (roots.length) {
        const first = roots.pop()
        root = { first: first, second: root, key: "column" + first.key, ratio: 1 / ++count }
    }
    if (root) measure(root)
    return root
}

function measure(node) {
    if (node.id) {
        node.minW = 210
        node.minH = 160
        return
    }
    const a = node.first, b = node.second
    measure(a)
    measure(b)
    node.minW = node.down ? Math.max(a.minW, b.minW) : a.minW + gap + b.minW
    node.minH = node.down ? a.minH + gap + b.minH : Math.max(a.minH, b.minH)
}

function arrange(root, width, height, zoom, ratios) {
    const plan = { cells: {}, handles: [] }
    if (zoom) plan.cells[zoom] = Qt.rect(0, 0, width, height)
    else if (root) divide(plan, root, 0, 0, width, height, ratios)
    return plan
}

// Only consider neighbors sharing part of the requested edge. Prefer the
// nearest edge, then the closest center. Wrap at the workspace boundary.
function neighbor(cells, id, direction, width, height) {
    const horizontal = direction === "left" || direction === "right"
    const forward = direction === "right" || direction === "down"
    const axis = horizontal ? "x" : "y", cross = horizontal ? "y" : "x"
    const size = horizontal ? "width" : "height", extent = horizontal ? "height" : "width"
    const start = cells[id]
    if (!start) return id
    let best = id, distance = Infinity, offset = Infinity
    for (const key of Object.keys(cells)) {
        const other = cells[key]
        if (Number(key) === id || other[cross] >= start[cross] + start[extent] ||
            start[cross] >= other[cross] + other[extent]) continue
        let delta = forward ? other[axis] - start[axis] - start[size]
                            : start[axis] - other[axis] - other[size]
        if (delta < 0) delta += (horizontal ? width : height) + gap
        const shift = Math.abs(other[cross] - start[cross] + (other[extent] - start[extent]) / 2)
        if (delta < distance || (delta === distance && shift < offset)) {
            best = Number(key)
            distance = delta
            offset = shift
        }
    }
    return best
}

function divide(plan, node, x, y, w, h, ratios) {
    if (node.id) {
        plan.cells[node.id] = Qt.rect(x, y, w, h)
        return
    }
    const down = !!node.down
    const span = (down ? h : w) - gap
    const key = node.key + (down ? "v" : "h")
    const preferred = Math.round(span * (ratios[key] || node.ratio || 0.5))
    const min = down ? "minH" : "minW"
    const cut = Math.max(node.first[min], Math.min(preferred, span - node.second[min]))
    const dx = down ? 0 : cut + gap, dy = down ? cut + gap : 0
    plan.handles.push({ key: key, down: down, span: span, cut: cut,
                        rect: down ? Qt.rect(x, y + cut, w, gap) : Qt.rect(x + cut, y, gap, h) })
    divide(plan, node.first, x, y, down ? w : cut, down ? cut : h, ratios)
    divide(plan, node.second, x + dx, y + dy, w - dx, h - dy, ratios)
}
