// Runs inside the page. Returns one line for every part that is wider than its own column, every two pictures or
// cards of the page's flow that lie over each other, and a page that scrolls sideways.
() => {
  const LIMIT = 1; // px: less is rounding
  const px = (value) => Number.parseFloat(value) || 0;
  const style = (one) => getComputedStyle(one);
  const box = (one) => one.getBoundingClientRect();
  const name = (one) => {
    const classes = (one.getAttribute('class') ?? '').trim().split(/\s+/).slice(0, 3).join('.');
    return one.tagName.toLowerCase() + (one.id ? `#${one.id}` : '') + (classes ? `.${classes}` : '');
  };
  const seen = (one) => one.checkVisibility({ opacityProperty: true, visibilityProperty: true });
  const inFlow = (one) => {
    const { position, display, float, transform } = style(one);
    const { width, height } = box(one);
    return (
      (position === 'static' || position === 'relative') &&
      !/^(none|contents|inline)$/.test(display) &&
      float === 'none' &&
      transform === 'none' &&
      width > LIMIT &&
      height > LIMIT
    );
  };
  const parentOf = (one) => {
    let parent = one.parentElement;
    while (parent && style(parent).display === 'contents') parent = parent.parentElement;
    return parent;
  };
  const found = new Set();

  const root = document.documentElement;
  const extra = root.scrollWidth - root.clientWidth;
  if (extra > 0) found.add(`the page scrolls sideways by ${extra} px`);

  // The columns of a grid as pairs of edges, or null when they can't be read off.
  const columnsOf = (grid) => {
    const { gridTemplateColumns, columnGap, justifyContent, direction, paddingLeft, paddingRight, borderLeftWidth } = style(grid);
    if (direction !== 'ltr' || !/^(normal|start|flex-start|left|stretch)$/.test(justifyContent)) return null;
    const widths = gridTemplateColumns.split(' ').map(Number.parseFloat);
    if (widths.some(Number.isNaN)) return null;
    const inner = grid.clientWidth - px(paddingLeft) - px(paddingRight);
    const gap = columnGap.endsWith('%') ? (px(columnGap) / 100) * inner : px(columnGap);
    let left = box(grid).left + px(borderLeftWidth) + px(paddingLeft) - grid.scrollLeft;
    return widths.map((width) => {
      const column = [left, left + width];
      left += width + gap;
      return column;
    });
  };
  // The right edge of the last column a part stands in; undefined when its place has a name and can't be read off.
  const columnRight = (one, columns) => {
    const { gridColumnStart: start, gridColumnEnd: end, marginLeft } = style(one);
    const line = (value) => (/^-?\d+$/.test(value) ? (Number(value) < 0 ? columns.length + 1 + Number(value) : Number(value) - 1) : null);
    if (line(end) !== null) return columns[line(end) - 1]?.[1];
    if (![start, end].every((value) => /^(auto|-?\d+|span \d+)$/.test(value))) return undefined;
    const first = line(start) ?? columns.findLastIndex(([left]) => left <= box(one).left - px(marginLeft) + LIMIT);
    const wide = Number(/span (\d+)/.exec(`${start} ${end}`)?.[1] ?? 1);
    return columns[first + wide - 1]?.[1];
  };

  const all = [...document.body.querySelectorAll('*')].filter((one) => !one.parentElement.closest('svg'));
  for (const one of all) {
    if (!inFlow(one) || !seen(one)) continue;
    const parent = parentOf(one);
    if (!parent || style(parent).overflowX !== 'visible' || style(parent).display === 'inline') continue;
    const { marginLeft, marginRight } = style(one);
    const mine = box(one);
    const its = box(parent);
    // A negative margin is there on purpose: what it moves is no fault.
    let over = Math.max(
      mine.right - its.right - Math.max(0, -px(marginRight)),
      its.left - mine.left - Math.max(0, -px(marginLeft)),
    );
    if (/grid$/.test(style(parent).display)) {
      const columns = columnsOf(parent);
      const right = columns && columnRight(one, columns);
      if (right !== null && right !== undefined)
        over = Math.max(over, mine.right - right - Math.max(0, -px(marginRight)));
    }
    // A small icon may stand a hair over its box.
    if (one.tagName === 'svg' && mine.width <= 24 && over <= 2) continue;
    if (over > LIMIT) found.add(`${name(one)} is ${over.toFixed(1)} px wider than its column in ${name(parent)}`);
  }

  // A fixed shape with a height limit must still fill its column. Without its shape a part that has no width of its own
  // does; when the two widths differ, the height limit has set the width. This also finds a part its parent cuts off.
  for (const one of all) {
    const { aspectRatio, minHeight, maxHeight } = style(one);
    if (aspectRatio === 'auto' || (px(minHeight) === 0 && maxHeight === 'none') || !inFlow(one) || !seen(one)) continue;
    const parent = parentOf(one);
    const { display, flexDirection } = style(parent);
    if (!/^(block|flow-root|list-item|grid)$/.test(display) && !(display === 'flex' && flexDirection.startsWith('column'))) continue;
    const mine = box(one).width;
    const before = one.getAttribute('style');
    one.style.setProperty('transition', 'none', 'important');
    one.style.setProperty('aspect-ratio', 'auto', 'important');
    const plain = box(one).width;
    if (before === null) one.removeAttribute('style');
    else one.setAttribute('style', before);
    const over = mine - plain;
    if (Math.abs(over) > LIMIT)
      found.add(`${name(one)} is ${Math.abs(over).toFixed(1)} px ${over > 0 ? 'wider' : 'narrower'} than its place: its height limit sets its width`);
  }

  // What a person sees of a part: cut by every parent that hides what sticks out.
  const visibleBox = (one) => {
    let { left, top, right, bottom } = box(one);
    for (let parent = one.parentElement; parent && parent !== document.body; parent = parent.parentElement) {
      const { overflowX, overflowY } = style(parent);
      if (overflowX === 'visible' && overflowY === 'visible') continue;
      const its = box(parent);
      left = Math.max(left, its.left);
      right = Math.min(right, its.right);
      top = Math.max(top, its.top);
      bottom = Math.min(bottom, its.bottom);
    }
    return { left, top, right, bottom };
  };
  // Moved on purpose: out of the flow, by a negative margin, by an offset or by a transform.
  const moved = (one) => {
    for (let at = one; at && at !== document.body; at = at.parentElement) {
      const { position, transform, float, marginLeft, marginTop, marginRight, marginBottom, left, top } = style(at);
      if (!/^(static|relative)$/.test(position) || transform !== 'none' || float !== 'none') return true;
      if ([marginLeft, marginTop, marginRight, marginBottom].some((margin) => px(margin) < 0)) return true;
      if (position === 'relative' && (px(left) !== 0 || px(top) !== 0)) return true;
    }
    return false;
  };
  const PICTURE = /^(img|video|canvas|iframe|svg)$/i;
  const drawn = (one) => {
    if (PICTURE.test(one.tagName)) return true;
    const { backgroundColor, backgroundImage, boxShadow, borderTopWidth, borderLeftWidth, display } = style(one);
    if (/^(inline|contents|none|table-.*)$/.test(display)) return false;
    const clear = /^(transparent|rgba\(.*, 0\))$/.test(backgroundColor);
    return !clear || backgroundImage !== 'none' || boxShadow !== 'none' || (px(borderTopWidth) > 0 && px(borderLeftWidth) > 0);
  };
  const parts = all
    .filter((one) => drawn(one) && box(one).width >= 32 && box(one).height >= 32 && seen(one) && !moved(one))
    .map((one) => ({ one, at: visibleBox(one) }));
  // Two parts put into the same place of a grid lie over each other on purpose.
  const samePlace = (one, other) => {
    let common = one.parentElement;
    while (common && !common.contains(other)) common = common.parentElement;
    if (!common || !/grid$/.test(style(common).display)) return false;
    const child = (part) => [...common.children].find((item) => item.contains(part));
    const place = (part) => {
      const { gridRowStart, gridColumnStart } = style(child(part));
      return /^\d+$/.test(gridRowStart) && /^\d+$/.test(gridColumnStart) ? `${gridRowStart}/${gridColumnStart}` : null;
    };
    return place(one) !== null && place(one) === place(other);
  };
  parts.forEach(({ one, at: a }, index) => {
    for (const { one: other, at: b } of parts.slice(index + 1)) {
      const x = Math.min(a.right, b.right) - Math.max(a.left, b.left);
      const y = Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top);
      if (x <= LIMIT || y <= LIMIT || one.contains(other) || samePlace(one, other)) continue;
      found.add(`${name(one)} and ${name(other)} lie over each other by ${x.toFixed(1)} x ${y.toFixed(1)} px`);
    }
  });
  return [...found];
};
