//! Only these two kinds consume space. The source cursor never enters the ink.
use crate::{
    typography::{legal_break, measure, proof_stop, red_width, Style, PITCH},
    LayoutSession,
};
use moye_model::{
    Annotation, AnnotationKind, BlockKind, Glyph, Ink, Lane, Punctuation, SourcePosition, StartRule,
};
use unicode_segmentation::UnicodeSegmentation;

#[derive(Default)]
pub(crate) struct Comments {
    pub inline: Vec<Inline>,
    pub paragraph: Option<Annotation>,
}

pub(crate) struct Inline {
    pub end: usize,
    note: Annotation,
    split: usize,
    rows: usize,
}

impl Comments {
    pub fn for_block(layout: &LayoutSession, block: usize) -> Option<Box<Self>> {
        if !layout.annotations_visible() || layout.annotations().is_empty() {
            return None;
        }
        let original = layout
            .source_position(SourcePosition { block, byte: 0 })
            .block;
        let items = layout.annotations();
        let first = items.partition_point(|a| a.range.block < original);
        let mut notes = Self::default();
        for a in items[first..]
            .iter()
            .take_while(|a| a.range.block == original)
        {
            match a.kind {
                AnnotationKind::Paragraph => notes.paragraph = Some(a.clone()),
                AnnotationKind::Inline => {
                    let text = &layout.document.blocks[block].text;
                    let mut end =
                        if a.range.end == layout.source_document().blocks[original].text.len() {
                            text.len()
                        } else {
                            layout
                                .printed_position(
                                    SourcePosition {
                                        block: original,
                                        byte: a.range.end,
                                    },
                                    false,
                                )
                                .expect("validated visible annotation")
                                .byte
                        };
                    // A sentence stop belongs to the selected word, not to
                    // the last small character of the inserted comment.
                    for cluster in text[end..].graphemes(true) {
                        let c = cluster.chars().next().unwrap();
                        if red_width(c).is_none()
                            || !proof_stop(text, end, c)
                            || layout.start_rule(SourcePosition { block, byte: end })
                                != StartRule::Auto
                            || layout.blocks[block].tail.is_some_and(|t| t.get() == end)
                        {
                            break;
                        }
                        end += cluster.len();
                    }
                    let chars: Vec<_> = a
                        .text
                        .graphemes(true)
                        .map(|s| s.chars().next().unwrap())
                        .collect();
                    let mid = chars.len().div_ceil(2);
                    let split = (1..chars.len())
                        .filter(|&i| legal_break(chars[i - 1], chars[i]))
                        .min_by_key(|&i| i.abs_diff(mid))
                        .unwrap_or(mid);
                    notes.inline.push(Inline {
                        end,
                        note: a.clone(),
                        split,
                        rows: split.max(chars.len() - split),
                    });
                }
                _ => {}
            }
        }
        (!notes.inline.is_empty() || notes.paragraph.is_some()).then(|| Box::new(notes))
    }
}

pub(crate) struct Placement {
    pub index: usize,
    y: f32,
    pitch: f32,
    size: f32,
    pub height: f32,
}

impl Inline {
    // Keep the last selected unit and its two small lines together. Only
    // compress when even a fresh column cannot accommodate the whole group.
    pub fn place(&self, index: usize, y: f32, style: Style, available: f32) -> Placement {
        let size = style.size * 0.46;
        let rows = self.rows as f32;
        let (pitch, height) = if let Some(grid) = style.grid {
            let cells = self.rows.div_ceil(2) as f32;
            let height = (cells * grid.pitch).min(available);
            ((grid.pitch * 0.5).min(height / rows), height)
        } else {
            let pitch = (size * 1.12).min(available / rows);
            (pitch, rows * pitch)
        };
        Placement {
            index,
            y,
            pitch,
            size: size.min(pitch * 0.94),
            height,
        }
    }

    pub fn draw(&self, place: &Placement, column: u16, x: f32, out: &mut Vec<Glyph>) {
        let shift = if self.rows == 1 && self.split == self.note.text.graphemes(true).count() {
            0.0
        } else {
            place.size * 0.56
        };
        for (i, text) in self.note.text.graphemes(true).enumerate() {
            let (lane, offset, row) = if i < self.split {
                (Lane::GlossRight, shift, i)
            } else {
                (Lane::GlossLeft, -shift, i - self.split)
            };
            let mut g = glyph(
                &self.note,
                text,
                column,
                x + offset,
                place.y + row as f32 * place.pitch,
                place.pitch,
            );
            g.lane = lane;
            g.font_size = place.size;
            out.push(g);
        }
    }
}

impl LayoutSession {
    pub(crate) fn paragraph_ink(&self, a: &Annotation, column: u16, x: f32, out: &mut Vec<Glyph>) {
        let mut y = f32::from(self.options.top_margin) + self.body_pitch() * 2.0;
        let room = 778.0 - f32::from(self.options.bottom_margin) - y;
        let units = |s: &str| measure(s.chars().next().unwrap(), None, Punctuation::Original).0;
        let pitch = (self.options.font_size * 0.75 * PITCH)
            .min(room / a.text.graphemes(true).map(units).sum::<f32>());
        for text in a.text.graphemes(true) {
            let mut g = glyph(a, text, column, x, y, pitch);
            g.advance *= units(text);
            y += g.advance;
            out.push(g);
        }
    }
}

pub(super) fn glyph(a: &Annotation, text: &str, column: u16, x: f32, y: f32, pitch: f32) -> Glyph {
    Glyph {
        text: text.to_owned(),
        display: None,
        source: a.range,
        column,
        x,
        y,
        advance: pitch,
        font_size: pitch * 0.9,
        kind: BlockKind::Note,
        lane: Lane::Main,
        wood: false,
        upright: false,
        vermilion: a.ink == Ink::Vermilion,
        hidden: false,
        wave: false,
        red_wave: false,
        side_stop: false,
        figure: Default::default(),
        name_line: false,
        color: None,
    }
}
