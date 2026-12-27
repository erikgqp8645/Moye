use super::compose::glyph;
use crate::{typography::legal_break, LayoutSession};
use moye_model::{
    Annotation, AnnotationKind, AnnotationLayer, AnnotationMark, BlockKind, Glyph, Lane, MarkShape,
    Page, SourcePosition, SourceRange,
};
use unicode_segmentation::UnicodeSegmentation;

impl LayoutSession {
    // The end of a work is the last printable source byte before the next
    // heading, not the bottom of the leaf on which the author selected text.
    pub(super) fn summary_ends(&self) -> &[(SourcePosition, usize)] {
        self.annotations.ends.get_or_init(|| {
            let blocks = &self.source_document().blocks;
            self.annotations()
                .iter()
                .enumerate()
                .filter_map(|(i, a)| {
                    let start = a.range.block;
                    if a.kind != AnnotationKind::Summary || !self.annotation_visible_block(start) {
                        return None;
                    }
                    let block = (start + 1..blocks.len())
                        .take_while(|&b| blocks[b].kind != BlockKind::Heading)
                        .filter(|&b| self.annotation_visible_block(b))
                        .last()
                        .unwrap_or(start);
                    Some((
                        SourcePosition {
                            block,
                            byte: blocks[block].text.len(),
                        },
                        i,
                    ))
                })
                .collect()
        })
    }

    fn summaries_on<'a>(
        &'a self,
        page: &'a Page,
        sources: &[SourceRange],
    ) -> Vec<(&'a Annotation, &'a Glyph)> {
        let ends = self.summary_ends();
        let mut summaries = Vec::new();
        if ends.is_empty() {
            return summaries;
        }
        // The last paragraph's separate column can be on the next leaf.
        for column in page.flow_ink.chunk_by(|a, b| a.column == b.column) {
            let g = &column[0];
            if g.lane == Lane::Main {
                let start = ends.partition_point(|(at, _)| at.block < g.source.block);
                for &(_, i) in ends[start..]
                    .iter()
                    .take_while(|(at, _)| at.block == g.source.block)
                {
                    summaries.push((&self.annotations()[i], g));
                }
            }
        }
        if let (Some(from), Some(to)) = (sources.first(), sources.last()) {
            let e = ends.partition_point(|(p, _)| (p.block, p.byte) <= (from.block, from.start));
            for &(p, i) in &ends[e..] {
                if (p.block, p.byte) > (to.block, to.end) {
                    break;
                }
                let n = sources.partition_point(|g| (g.block, g.end) < (p.block, p.byte));
                let g = &page.glyphs[n];
                if !self
                    .plan(g.source.block)
                    .comments
                    .as_ref()
                    .is_some_and(|c| c.paragraph.is_some())
                {
                    summaries.push((&self.annotations()[i], g));
                }
            }
        }
        summaries.sort_by_key(|(_, g)| g.column);
        summaries
    }

    /// Call on one final imposed leaf, before joining the two halves for print.
    pub fn annotation_layer(&self, page: &Page) -> AnnotationLayer {
        let mut layer = AnnotationLayer::default();
        if !self.annotations_visible() {
            return layer;
        }
        layer.glyphs.clone_from(&page.flow_ink);
        let Some(first) = page
            .glyphs
            .first()
            .or_else(|| page.flow_ink.first())
            .filter(|_| !self.annotations().is_empty())
        else {
            return layer;
        };
        let sources: Vec<_> = page
            .glyphs
            .iter()
            .map(|g| self.source_range(g.source))
            .collect();
        let step = 451.0 / f32::from(self.options.columns);
        let right = first.x + (f32::from(first.column) + 0.5) * step;
        let summaries = self.summaries_on(page, &sources);
        let print_summaries = |layer: &mut AnnotationLayer| {
            margin(
                layer,
                &summaries,
                right,
                self.options.bottom_margin,
                Some(page.height),
            );
        };
        let Some(from) = sources.first() else {
            print_summaries(&mut layer);
            return layer;
        };
        let to = sources.last().unwrap();
        let mut brows = Vec::new();
        let mut sides = Vec::new();
        let start = self
            .annotations()
            .partition_point(|a| a.range.block < from.block);
        for a in &self.annotations()[start..] {
            let r = a.range;
            if (r.block, r.start) >= (to.block, to.end) {
                break;
            }
            if (r.block, r.end) <= (from.block, from.start) {
                continue;
            }
            let mut n = sources.partition_point(|g| (g.block, g.end) <= (r.block, r.start));
            if sources[n].block != r.block {
                continue;
            }
            // A mark on the zero in 10 belongs beside 十 after contraction.
            // Keep the manuscript range intact and draw the shared slot once.
            let starts_here = sources[n].start == r.start;
            while n > 0 && page.glyphs[n].display.as_deref() == Some("") {
                n -= 1;
            }
            let shape = match a.kind {
                AnnotationKind::Brow => {
                    if starts_here {
                        brows.push((a, &page.glyphs[n]));
                    }
                    continue;
                }
                AnnotationKind::Side => {
                    if starts_here {
                        sides.push((a, &page.glyphs[n]));
                    }
                    continue;
                }
                AnnotationKind::Summary | AnnotationKind::Inline | AnnotationKind::Paragraph => {
                    continue
                }
                AnnotationKind::Circle => MarkShape::Circle,
                AnnotationKind::Dot => MarkShape::Dot,
                AnnotationKind::Sideline => MarkShape::Sideline,
            };
            for (g, s) in page.glyphs[n..].iter().zip(&sources[n..]) {
                if s.block != r.block || s.start >= r.end {
                    break;
                }
                if g.hidden || g.advance <= 0.0 || g.text.trim().is_empty() {
                    continue;
                }
                let size = g.font_size;
                let (rx, ry) = match shape {
                    MarkShape::Sideline => (size * 0.038, g.advance * 0.39),
                    MarkShape::Circle | MarkShape::Dot => {
                        let radius = (size
                            * if matches!(shape, MarkShape::Circle) {
                                0.082
                            } else {
                                0.065
                            })
                        .min(g.advance * 0.3);
                        (radius, radius)
                    }
                };
                // Keep a double-marked title's right-hand name line clear.
                let x = g.x + size * if g.wave && g.name_line { 0.41 } else { 0.515 };
                layer.marks.push(AnnotationMark {
                    shape,
                    ink: a.ink,
                    x,
                    y: g.y + g.advance / 2.0,
                    rx,
                    ry,
                });
            }
        }
        for (a, anchor) in sides {
            let centre = right - (f32::from(anchor.column) + 0.5) * step;
            if !self.side_ink(&mut layer, page, a, anchor, centre, step) {
                // A full-width face can leave literally no intercolumn space.
                // Keep the text legible in the brow rather than overprint it.
                brows.push((a, anchor));
            }
        }
        brows.sort_by_key(|(_, g)| g.column);
        margin(&mut layer, &brows, right, self.options.top_margin, None);
        print_summaries(&mut layer);
        layer
    }

    fn side_ink(
        &self,
        layer: &mut AnnotationLayer,
        page: &Page,
        a: &Annotation,
        anchor: &Glyph,
        centre: f32,
        step: f32,
    ) -> bool {
        let rows = a.text.graphemes(true).count() as f32;
        let top = f32::from(self.options.top_margin);
        let bottom = page.height - f32::from(self.options.bottom_margin);
        let mut pitch = (self.options.font_size * 0.52).min(16.0);
        while pitch >= 4.0 {
            let height = rows * pitch;
            let y =
                (anchor.y + (anchor.advance - height).max(0.0) * 0.5).clamp(top, bottom - height);
            for dir in [1.0, -1.0] {
                let gap = ((step - pitch) * 0.5 - 0.6).min(anchor.font_size * 0.64 + pitch * 0.5);
                let x = centre + dir * gap;
                let hits = |cx: f32, cy: f32, width: f32, h: f32| {
                    (x - cx).abs() < (pitch + width) * 0.5 && cy < y + height && cy + h > y
                };
                if page.glyphs.iter().chain(&layer.glyphs).any(|g| {
                    !g.hidden
                        && hits(
                            g.x,
                            g.y,
                            g.font_size * if g.name_line || g.wave { 1.12 } else { 1.0 },
                            g.advance,
                        )
                }) || layer
                    .marks
                    .iter()
                    .any(|m| hits(m.x, m.y - m.ry, 2.4 * m.rx, 2.0 * m.ry))
                {
                    continue;
                }
                for (i, text) in a.text.graphemes(true).enumerate() {
                    layer.glyphs.push(glyph(
                        a,
                        text,
                        anchor.column,
                        x,
                        y + i as f32 * pitch,
                        pitch,
                    ));
                }
                return true;
            }
            pitch *= 0.9;
        }
        false
    }
}

fn runs(text: &str, rows: usize) -> Vec<&str> {
    let mut rest = text;
    let mut lines = Vec::new();
    while let Some((limit, _)) = rest.grapheme_indices(true).nth(rows) {
        let split = rest[..limit]
            .grapheme_indices(true)
            .map(|(i, g)| i + g.len())
            .rfind(|&i| {
                legal_break(
                    rest[..i].chars().next_back().unwrap(),
                    rest[i..].chars().next().unwrap(),
                )
            })
            .unwrap_or(limit);
        let (line, tail) = rest.split_at(split);
        lines.push(line);
        rest = tail;
    }
    lines.push(rest);
    lines
}

// Reserve space for all subsequent comments before aligning to a column.
// Dense pages first wrap into more vertical runs and then reduce the type.
fn margin(
    layer: &mut AnnotationLayer,
    notes: &[(&Annotation, &Glyph)],
    right: f32,
    margin: u8,
    bottom: Option<f32>,
) {
    if notes.is_empty() {
        return;
    }
    // Leave room for the outer rule (15.5 pt) and the edge of the sheet.
    let height = f32::from(margin) - 29.0;
    let mut rows = (height / 14.0).round().max(2.0) as usize;
    let (lines, pitch, mut remaining) = loop {
        let lines: Vec<_> = notes.iter().map(|(a, _)| runs(&a.text, rows)).collect();
        let columns = lines.iter().map(|l| l.len() as f32 + 0.6).sum::<f32>();
        let pitch = (height / rows as f32).min(414.0 / columns);
        if (height / pitch).floor() as usize <= rows || lines.iter().all(|l| l.len() == 1) {
            break (lines, pitch, columns * pitch);
        }
        rows += 1;
    };
    let left = right - 432.0;
    let mut edge = right - 18.0;
    let top = bottom.map_or(11.0, |h| h - 11.0 - height);
    for (&(a, anchor), runs) in notes.iter().zip(lines) {
        let width = (runs.len() as f32 + 0.6) * pitch;
        let x = (anchor.x + pitch * 0.5).max(left + remaining).min(edge) - pitch * 0.5;
        for (col, run) in runs.into_iter().enumerate() {
            for (row, text) in run.graphemes(true).enumerate() {
                layer.glyphs.push(glyph(
                    a,
                    text,
                    anchor.column,
                    x - col as f32 * pitch,
                    top + row as f32 * pitch,
                    pitch,
                ));
            }
        }
        edge = x + pitch * 0.5 - width;
        remaining -= width;
    }
}
