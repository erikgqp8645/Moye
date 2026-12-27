use crate::annotation::compose::{Comments, Placement};
use crate::markup::{volume_heading, work_parts, Imprint, Markup, EMPTY};
use crate::numbers::{self, Run};
use crate::study::Layer;
use crate::typography::{
    genre, legal_break, measure, plain_stop, punctuation, title_note, Ink, Style, BODY, PITCH,
};
use crate::{LayoutSession, SamplePage, SamplePages};
use moye_model::{
    BlockKind, BookMarks, Digits, Glyph, Lane, Punctuation, QuoteStyle, ReadingLayer,
    SourcePosition, SourceRange, StopPosition,
};
use std::ops::Range;
use unicode_segmentation::UnicodeSegmentation;

pub(super) struct Plan {
    pub style: Style,
    pub comments: Option<Box<Comments>>,
    marks: Option<Box<Markup>>,
    numbers: Vec<Run>,
    options: ColumnOptions,
}

// Do not duplicate running titles and cover ornament strings for each paragraph.
#[derive(Clone, Copy)]
struct ColumnOptions {
    columns: u16,
    font_size: f32,
    punctuation: Punctuation,
    gloss: Option<f32>,
    stop_position: StopPosition,
    full_stops: bool,
    quote_style: QuoteStyle,
    book_marks: BookMarks,
    red_book_wave: bool,
}

/// A column's scratch space contains byte offsets, never owned strings. Only
/// the requested page needs to copy graphemes into externally visible glyphs.
#[derive(Default)]
pub(super) struct Column {
    cells: Vec<Cell>,
    ink: Vec<Placement>,
    bottom: f32,
}

struct Cell {
    start: usize,
    end: usize,
    c: char,
    offset: f32,
    y: f32,
    size: f32,
    advance: f32,
    lane: Lane,
    upright: bool,
    hidden: bool,
    ink: Ink,
    wave: bool,
    red_wave: bool,
    form: Form,
}

#[derive(Clone, Copy, Default)]
enum Form {
    #[default]
    Source,
    Corner(char),
    Stop(f32),
    Horizontal(f32),
    Han([char; 2]),
}

impl Cell {
    fn position(&self) -> (f32, f32) {
        match self.form {
            Form::Stop(dy) => (self.y + dy, self.size * 0.22),
            Form::Horizontal(dy) => (self.y + dy, self.size),
            _ => (self.y, self.advance),
        }
    }
}

impl Column {
    pub fn bottom(&self) -> f32 {
        self.bottom
    }

    pub fn draw_ink(&self, plan: &Plan, column: u16, x: f32, out: &mut Vec<Glyph>) {
        if let Some(notes) = &plan.comments {
            let end = self.cells.last().unwrap().end;
            for place in &self.ink {
                let note = &notes.inline[place.index];
                if note.end <= end {
                    note.draw(place, column, x, out);
                }
            }
        }
    }

    pub fn record_samples(
        &self,
        samples: &mut SamplePages,
        block: usize,
        kind: BlockKind,
        layer: Layer,
    ) {
        let first = |gloss| {
            self.cells
                .iter()
                .find(|c| (c.lane != Lane::Main) == gloss && !c.hidden && !c.c.is_whitespace())
                .map(|cell| SamplePage {
                    index: samples.checked_pages,
                    source: SourcePosition {
                        block,
                        byte: cell.start,
                    },
                })
        };
        if samples.gloss.is_none() {
            samples.gloss = first(true);
        }
        match (kind, layer) {
            // Other editorial layers also use note type, but aren't annotations.
            (BlockKind::Note, Layer::Plain | Layer::Notes) if samples.notes.is_none() => {
                samples.notes = first(false);
            }
            (BlockKind::Verse | BlockKind::Lyric, _) if samples.poetry.is_none() => {
                samples.poetry = first(false);
            }
            _ => {}
        }
    }

    pub fn glyphs<'a>(
        &'a self,
        text: &'a str,
        block: usize,
        kind: BlockKind,
        column: u16,
        x: f32,
    ) -> impl Iterator<Item = Glyph> + 'a {
        self.cells.iter().map(move |cell| Glyph {
            text: text[cell.start..cell.end].to_owned(),
            display: match cell.form {
                Form::Corner(c) => Some(c.to_string()),
                Form::Han(chars) => Some(chars.into_iter().take_while(|&c| c != '\0').collect()),
                _ => None,
            },
            source: SourceRange {
                block,
                start: cell.start,
                end: cell.end,
            },
            column,
            x: x + cell.offset,
            y: cell.position().0,
            advance: cell.position().1,
            font_size: cell.size,
            kind,
            lane: cell.lane,
            upright: cell.upright,
            wood: matches!(cell.ink, Ink::Wood | Ink::Red),
            vermilion: matches!(cell.ink, Ink::Red | Ink::Accent),
            hidden: cell.hidden,
            wave: cell.wave,
            red_wave: cell.red_wave,
            side_stop: matches!(cell.form, Form::Stop(dy) if dy < 0.),
            figure: match cell.form {
                Form::Horizontal(_) => Digits::Horizontal,
                Form::Han(_) => Digits::Han,
                _ => Digits::Original,
            },
            name_line: false,
            color: None,
        })
    }
}

impl Plan {
    pub fn markup(&self) -> &Markup {
        self.marks.as_deref().unwrap_or(&EMPTY)
    }

    fn number(&self, at: usize, end: usize) -> Option<&Run> {
        let i = self.numbers.partition_point(|r| r.span.start < at);
        self.numbers
            .get(i)
            .filter(|r| r.span.start == at && r.span.end <= end)
    }

    // Every source digit has its own editable range, even when 25 takes
    // one horizontal cell or three vertical characters (二十 + 五).
    fn figures(
        &self,
        text: &str,
        run: &Run,
        y: f32,
        size: f32,
        pitch: f32,
        cells: &mut Vec<Cell>,
    ) -> f32 {
        let n = run.span.len();
        let han = (run.mode == Digits::Han).then(|| run.han(text));
        let count = han.as_ref().map_or(1, |s| s.chars().count());
        let mut chars = han.as_deref().unwrap_or_default().chars();
        let step = size / n as f32;
        for (i, at) in run.span.clone().enumerate() {
            let (form, offset, top, advance, face) = if han.is_some() {
                let a = (i * count).div_ceil(n);
                let b = ((i + 1) * count).div_ceil(n);
                let mut part = ['\0'; 2];
                for c in &mut part[..b - a] {
                    *c = chars.next().unwrap();
                }
                (
                    Form::Han(part),
                    0.,
                    y + a as f32 * pitch,
                    (b - a) as f32 * pitch,
                    size,
                )
            } else {
                let face = (step * 1.9).min(size);
                (
                    Form::Horizontal((pitch - face) * 0.5),
                    (i as f32 + 0.5 - n as f32 * 0.5) * step,
                    y,
                    if i + 1 == n { pitch } else { 0. },
                    face,
                )
            };
            let book = self.markup().wave(at);
            cells.push(Cell {
                start: at,
                end: at + 1,
                c: text.as_bytes()[at] as char,
                offset,
                y: top,
                size: face,
                advance,
                lane: Lane::Main,
                upright: false,
                hidden: false,
                ink: Ink::Text,
                wave: (book
                    || self
                        .markup()
                        .heading
                        .as_ref()
                        .is_some_and(|r| r.contains(&at)))
                    && (han.is_some() || i == 0),
                red_wave: book && self.options.red_book_wave,
                form,
            });
        }
        count as f32 * pitch
    }

    fn punctuation(&self, text: &str, at: usize, c: char, gloss: bool) -> (bool, Form) {
        let o = self.options;
        let wood = o.punctuation.dotted();
        let marks = self.markup();
        let default = wood && (gloss && punctuation(c) || marks.hidden_mark(text, at, c));
        if o.punctuation == Punctuation::Plain {
            return (plain_stop(text, at, c), Form::Source);
        }
        if matches!(c, '《' | '》') {
            return (
                match o.book_marks {
                    BookMarks::Auto => default,
                    BookMarks::Hidden => true,
                    BookMarks::Wave => marks.book_mark(at, c),
                    BookMarks::Original => false,
                },
                Form::Source,
            );
        }
        if o.quote_style != QuoteStyle::Auto {
            if let Some(corner) = marks.corner(text, at, c) {
                return (
                    o.quote_style == QuoteStyle::Hidden,
                    if o.quote_style == QuoteStyle::Corner {
                        Form::Corner(corner)
                    } else {
                        Form::Source
                    },
                );
            }
        }
        (default, Form::Source)
    }

    pub fn new(layout: &LayoutSession, index: usize) -> Self {
        let block = &layout.document.blocks[index];
        let options = layout.options;
        let layer = layout.blocks[index].layer;
        let wood = options.punctuation.dotted();
        let reading = layout.blocks[index].reading;
        let glosses = reading == ReadingLayer::Auto
            && !layout.contents
            && block.kind != BlockKind::Note
            && layer.label().is_none()
            && layer != Layer::Source;
        let mut marks = Markup::scan(
            block,
            options,
            layout.notes.in_block(index),
            layout.chapter_flow,
            glosses,
        );
        if reading == ReadingLayer::Gloss {
            let marks = marks.get_or_insert_with(Box::default);
            // Preserve linked markers as indivisible horizontal runs.
            let mut at = 0;
            for marker in &marks.markers {
                if at < marker.start {
                    marks.notes.push(at..marker.start);
                }
                at = marker.end;
            }
            if at < block.text.len() {
                marks.notes.push(at..block.text.len());
            }
        }
        if layer == Layer::Work && wood {
            marks.get_or_insert_with(Box::default).imprint =
                Some(Imprint::new(&block.text, options.font_size / BODY));
        }
        if options.title_wave
            && !layout.contents
            && block.kind == BlockKind::Heading
            && !volume_heading(&block.text)
            && genre(&block.text).is_none()
        {
            let text = &block.text;
            let title = if let Some((_, _, rest)) = work_parts(text) {
                rest.split_once('】').map(|(name, _)| {
                    let start = text.len() - rest.len();
                    start..start + name.len()
                })
            } else {
                Some(0..text.len())
            };
            marks.get_or_insert_with(Box::default).heading = title;
        }
        let markup = marks.as_deref().unwrap_or(&EMPTY);
        Self {
            style: Style::new(layout, index, markup),
            comments: Comments::for_block(layout, index),
            marks,
            numbers: numbers::scan(layout, index),
            options: ColumnOptions {
                columns: options.columns,
                font_size: options.font_size,
                punctuation: options.punctuation,
                stop_position: options.stop_position,
                full_stops: options.full_stops,
                quote_style: options.quote_style,
                book_marks: options.book_marks,
                red_book_wave: options.red_book_wave,
                gloss: (options.design.sizes.gloss != 0).then(|| {
                    options
                        .design
                        .sizes
                        .size(options.design.sizes.gloss, options.font_size, 0.)
                }),
            },
        }
    }

    // A paired marker occupies one horizontal box, but every original
    // grapheme remains independently searchable and addressable.
    fn marker(
        &self,
        text: &str,
        span: Range<usize>,
        y: f32,
        style: Style,
        cells: &mut Vec<Cell>,
    ) -> f32 {
        let scale = style.grid.map_or(self.options.font_size, |_| style.size) / BODY;
        let height = style
            .grid
            .map_or((17.0 * scale).max(style.size * 0.68), |g| g.pitch);
        // Snap the small red type to the shared PDF/SVG half-point grid,
        // taking the inset out of the box, not the following line's pitch.
        let top = (y * 2.0).ceil() * 0.5;
        let width = (451.0 / f32::from(self.options.columns) - 3.0).min(33.0 * scale);
        let label = &text[span.clone()];
        let count = label.chars().count() as f32;
        let step = width / count;
        let size = (14.0 * scale).min(if label.is_ascii() { 1.2 * step } else { step });
        // InkLeaf's vertical forms were quarter-turned in font preparation.
        // Only the brackets need to keep that turn; digits and [] do not.
        let vertical_form = label.starts_with(['(', '（', '〔', '【']);
        let step = if vertical_form { size * 0.6 } else { step };
        for (i, (byte, c)) in label.char_indices().enumerate() {
            let start = span.start + byte;
            cells.push(Cell {
                start,
                end: start + c.len_utf8(),
                c,
                offset: (i as f32 + 0.5 - count * 0.5) * step,
                y: top,
                size,
                advance: height - (top - y),
                lane: Lane::Main,
                upright: vertical_form && !c.is_ascii_digit(),
                hidden: false,
                ink: Ink::Accent,
                wave: false,
                red_wave: false,
                form: Form::Source,
            });
        }
        height
    }

    fn gloss(
        &self,
        text: &str,
        range: Range<usize>,
        y: f32,
        style: Style,
        cells: &mut Vec<Cell>,
    ) -> f32 {
        let wood = self.options.punctuation.dotted();
        let grid = style.grid;
        let body_size = grid.map_or(self.options.font_size, |_| style.size);
        let scale = (body_size / BODY).min(451.0 / f32::from(self.options.columns) / 30.2);
        let size = self.options.gloss.map_or(14.0 * scale, |s| {
            s.min(451. / f32::from(self.options.columns) * 14. / 30.2)
                .min(grid.map_or(f32::MAX, |g| g.pitch / (2. * PITCH)))
        });
        let scale = size / 14.;
        let pad = if wood { 2.0 } else { 1.0 } * scale;
        let available = style.limit - style.first;
        let capacity = match grid {
            Some(grid) => 2 * (available / grid.pitch).round() as usize,
            None => ((available - pad) / (size * PITCH)).floor() as usize,
        }
        .min(36);
        let limit = (capacity * 2).min(60);
        let begin = cells.len();
        let mut visible = Vec::with_capacity(limit + 1);
        let pitch = grid.map_or(size * PITCH, |g| g.pitch * 0.5);
        let mut skip = range.start;
        let mut units = 0;
        let mut weights = Vec::with_capacity(limit + 1);
        for (offset, cluster) in text[range.start..].grapheme_indices(true) {
            let start = range.start + offset;
            if start >= range.end {
                break;
            }
            if start < skip {
                continue;
            }
            let c = cluster.chars().next().unwrap();
            if let Some(run) = self.number(start, range.end) {
                visible.push(cells.len());
                skip = run.span.end;
                let height = self.figures(text, run, y, size, pitch, cells);
                units += (height / pitch).round() as usize;
                weights.push(units);
                if units > limit {
                    break;
                }
                continue;
            }
            let (hidden, form) = self.punctuation(text, start, c, true);
            if !hidden {
                visible.push(cells.len());
                units += 1;
                weights.push(units);
            }
            let book = !hidden && self.markup().wave(start);
            cells.push(Cell {
                start,
                end: start + cluster.len(),
                c,
                offset: 0.0,
                y,
                size,
                advance: if hidden {
                    0.0
                } else if let Some(grid) = grid {
                    grid.pitch * 0.5
                } else if self.options.full_stops && plain_stop(text, start, c) {
                    pitch
                } else if matches!(c, '《' | '》') {
                    measure(c, None, Punctuation::Original).0 * size * PITCH
                } else {
                    measure(c, None, self.options.punctuation).0 * size * PITCH
                },
                lane: Lane::GlossRight,
                upright: false,
                hidden,
                ink: if hidden && wood { Ink::Wood } else { Ink::Text },
                wave: book,
                red_wave: book && self.options.red_book_wave,
                form,
            });
            if units > limit {
                break;
            }
        }
        if visible.is_empty() {
            return 0.0;
        }
        // Keep the trailing punctuation on its line. Balance *visible* units,
        // including a one-cell annotation with no legal interior break.
        let legal = |i: usize| {
            i == visible.len() || legal_break(cells[visible[i - 1]].c, cells[visible[i]].c)
        };
        let mut count = weights.partition_point(|&n| n <= limit);
        while count > 2 && !legal(count) {
            count -= 1;
        }
        let split = loop {
            let total = weights[count - 1];
            let fits = |i: usize| weights[i - 1] <= capacity && total - weights[i - 1] <= capacity;
            let distance = |&i: &usize| weights[i - 1].abs_diff(total.div_ceil(2));
            if let Some(i) = (1..count)
                .filter(|&i| fits(i) && legal(i))
                .min_by_key(distance)
            {
                break i;
            }
            if total <= capacity {
                break count;
            }
            if let Some(i) = (1..count).filter(|&i| fits(i)).min_by_key(distance) {
                break i;
            }
            count -= 1;
        };
        if count < visible.len() {
            cells.truncate(visible[count]);
        }
        let middle = if split == count {
            cells.len()
        } else {
            visible[split]
        };
        let (right, left) = cells[begin..].split_at_mut(middle - begin);
        let shift = if left.is_empty() { 0.0 } else { 8.1 * scale };
        let place = |line: &mut [Cell], lane, offset| {
            let mut height = 0.0;
            for cell in line {
                cell.lane = lane;
                cell.offset += offset;
                cell.y = y + height;
                height += cell.advance;
            }
            height
        };
        let right = place(right, Lane::GlossRight, shift);
        let left = place(left, Lane::GlossLeft, -shift);
        let height = right.max(left);
        grid.map_or(height + pad, |g| g.gloss_height(height))
    }

    /// Return the exclusive UTF-8 end. A gloss pair is a single break unit:
    /// if its following stop does not fit, the pair moves with the stop.
    pub fn column(
        &self,
        text: &str,
        start: usize,
        style: Style,
        layer: Layer,
        initial: Option<f32>,
        column: &mut Column,
    ) -> usize {
        let cells = &mut column.cells;
        cells.clear();
        column.ink.clear();
        let inline = self.comments.as_ref().map_or(&[][..], |c| &c.inline[..]);
        let mut comment = inline.partition_point(|a| a.end <= start);
        let wood = self.options.punctuation.dotted();
        let marks = self.markup();
        let mut note_index = marks.notes.partition_point(|r| r.end <= start);
        let mut marker_index = marks.markers.partition_point(|r| r.end <= start);
        let mut at = start;
        let stanza = style.kind == BlockKind::Lyric && text[..start].ends_with(char::is_whitespace);
        let mut y = initial.unwrap_or(if at == 0 || stanza {
            style.first
        } else {
            style.top
        });
        let mut previous = None;
        let mut last_break = None;
        let mut phrase_break = None;
        let mut end_phrase = false;
        let mut phrases = 0;
        while at < text.len() {
            let before = cells.len();
            let note = marks
                .notes
                .get(note_index)
                .filter(|r| r.start <= at && layer != Layer::Notes);
            let marker = marks.markers.get(marker_index).filter(|r| r.start == at);
            let (mut height, symbol) = if let Some(span) = marker {
                marker_index += 1;
                (
                    self.marker(text, span.clone(), y, style, cells),
                    Some('\u{fffc}'),
                )
            } else if let Some(range) = note.filter(|_| style.kind != BlockKind::Heading) {
                let mut end = range.end.min(text.len());
                let mut gloss_style = style;
                if let Some(a) = inline.get(comment).filter(|a| a.end <= end) {
                    // Break a source gloss for the comment only after the
                    // whole numeral, even when just one digit was selected.
                    let run = self.numbers.partition_point(|r| r.span.end <= a.end);
                    end = self
                        .numbers
                        .get(run)
                        .filter(|r| r.span.start < a.end && r.span.end <= end)
                        .map_or(a.end, |r| r.span.end);
                    // A change of reading layer can turn a former selection
                    // into a long source gloss. Leave its final pair room for ink.
                    let room = style.limit - style.first;
                    let reserve = a.place(comment, y, style, room * 0.5).height;
                    gloss_style.limit -= reserve;
                }
                let height = self.gloss(text, at..end, y, gloss_style, cells);
                (height, (height > 0.0).then_some('\u{fffc}'))
            } else if let Some(run) = self
                .number(at, text.len())
                .filter(|_| marks.imprint.as_ref().is_none_or(|m| m.name.contains(&at)))
            {
                let size = if note.is_some() {
                    style.size * title_note(layer)
                } else {
                    style.size
                };
                let pitch = style.grid.map_or(size * PITCH, |g| g.pitch);
                (
                    self.figures(text, run, y, size, pitch, cells),
                    Some(text.as_bytes()[run.span.end - 1] as char),
                )
            } else {
                let cluster = text[at..].graphemes(true).next().unwrap();
                let c = cluster.chars().next().unwrap();
                let stanza = style.kind == BlockKind::Lyric && c.is_whitespace();
                let imprint = marks
                    .imprint
                    .as_ref()
                    .filter(|m| layer == Layer::Work && !m.name.contains(&at));
                let (suppressed, mut form) = self.punctuation(text, at, c, false);
                let plain = suppressed && self.options.punctuation == Punctuation::Plain;
                let removed = stanza || suppressed && !plain;
                // In proportional flow the invisible ends of a book line
                // retain their measured widths and participate in kinsoku.
                let hidden = suppressed
                    || stanza
                    || imprint.is_some()
                    || wood && self.options.book_marks == BookMarks::Auto && marks.book_mark(at, c);
                let size = if let Some(m) = imprint {
                    if at < m.name.start {
                        m.prefix_size
                    } else {
                        8.0 * self.options.font_size / BODY
                    }
                } else if note.is_some() {
                    style.size * title_note(layer)
                } else if hidden && style.kind == BlockKind::Heading {
                    // A restored quote belongs to the preceding title run.
                    cells.last().map_or(style.size, |last| last.size)
                } else {
                    style.size
                };
                let stops = if style.kind == BlockKind::Heading && note.is_none()
                    || matches!(c, '《' | '》')
                        && matches!(
                            self.options.book_marks,
                            BookMarks::Original | BookMarks::Wave
                        ) {
                    Punctuation::Original
                } else {
                    self.options.punctuation
                };
                let printed = if let Form::Corner(ch) = form { ch } else { c };
                let (width, ink) = measure(printed, previous, stops);
                let dot = stops.dotted()
                    && matches!(ink, Ink::Red | Ink::Wood)
                    && width < 0.25
                    && !hidden;
                let full = self.options.full_stops && !hidden && plain_stop(text, at, c);
                let floating = dot
                    && !full
                    && self.options.stop_position != StopPosition::Auto
                    && previous.is_some_and(|p| !punctuation(p) && p != '\u{fffc}');
                if floating {
                    let bottom = cells
                        .iter()
                        .rev()
                        .find(|cell| !cell.hidden)
                        .map_or(0., |cell| {
                            if matches!(cell.form, Form::Han(_)) {
                                style.grid.map_or(size * PITCH, |g| g.pitch)
                            } else {
                                y - cell.y
                            }
                        });
                    form = Form::Stop(
                        -bottom
                            + size
                                * if self.options.stop_position == StopPosition::Side {
                                    0.42
                                } else {
                                    0.80
                                },
                    );
                } else if full && dot {
                    form = Form::Stop(
                        (style.grid.map_or(size * PITCH, |g| g.pitch) - width * size) * 0.5,
                    );
                }
                // A hidden stop still delimits a verse or a couplet.
                let advance = if floating {
                    0.
                } else if let Some(grid) = style.grid {
                    if hidden {
                        0.0
                    } else {
                        grid.pitch
                    }
                } else if removed || plain {
                    0.0
                } else {
                    (if full { 1. } else { width }) * PITCH * size
                };
                let book =
                    !hidden && marks.wave(at) && self.options.punctuation != Punctuation::Plain;
                cells.push(Cell {
                    start: at,
                    end: at + cluster.len(),
                    c: printed,
                    offset: 0.0,
                    y,
                    size,
                    advance,
                    lane: Lane::Main,
                    upright: false,
                    hidden,
                    ink: if layer == Layer::Category {
                        Ink::Accent
                    } else if removed && !stanza {
                        Ink::Wood
                    } else {
                        ink
                    },
                    wave: !hidden
                        && (book
                            || note.is_none()
                                && layer != Layer::Byline
                                && marks.heading.as_ref().is_some_and(|r| r.contains(&at))
                                && !c.is_whitespace()
                                && !punctuation(c)),
                    red_wave: book && self.options.red_book_wave,
                    form,
                });
                if stanza && previous.is_some() {
                    end_phrase = true;
                }
                let skip_break = removed || hidden && style.grid.is_some();
                (advance, (!skip_break).then_some(printed))
            };
            if let (Some(left), Some(right)) = (previous, symbol) {
                if marker.is_none() && legal_break(left, right) {
                    if end_phrase {
                        cells.truncate(before);
                        return at;
                    }
                    last_break = Some((at, before));
                    if layer != Layer::RunningVerse
                        && matches!(style.kind, BlockKind::Lyric | BlockKind::Verse)
                        && "，。、：；！？".contains(left)
                        && y > style.top + (style.limit - style.top) * 0.6
                    {
                        phrase_break = last_break;
                    }
                }
            }
            let end = cells.last().unwrap().end;
            if inline.get(comment).is_some_and(|a| a.end <= end) {
                let following = inline[comment..].partition_point(|a| a.end <= end);
                for (i, note) in inline[comment..comment + following].iter().enumerate() {
                    let room = if before == 0 && initial.is_none() {
                        (style.limit - y - height) / (following - i) as f32
                    } else {
                        f32::INFINITY
                    };
                    let place = note.place(comment + i, y + height, style, room);
                    height += place.height;
                    column.ink.push(place);
                }
                comment += following;
            }
            if y + height > style.limit + 0.001 {
                // Even a pathological sequence of forbidden stops must progress.
                let (next, keep) = phrase_break.or(last_break).unwrap_or((at, before));
                debug_assert!(next > start || initial.is_some());
                cells.truncate(keep);
                return next;
            }
            if let Some(c) = symbol {
                previous = Some(c);
                if style.paired && "，。！？；".contains(c) {
                    phrases += 1;
                    end_phrase = phrases == 2;
                } else if style.kind == BlockKind::Verse
                    && layer != Layer::RunningVerse
                    && "。！？".contains(c)
                {
                    end_phrase = true;
                }
            }
            y += height;
            if let Some(grid) = style.grid {
                y = grid.snap(y);
            }
            at = end;
            while marks.notes.get(note_index).is_some_and(|r| at >= r.end) {
                note_index += 1;
            }
        }
        let last = cells.last().unwrap();
        column.bottom = if column.ink.is_empty() {
            last.y + last.advance
        } else {
            y
        };
        at
    }
}
