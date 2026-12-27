//! Shared document and positioned page data. No renderer or FFI dependencies.

use serde::{Deserialize, Serialize};

mod annotation;
mod design;
mod flow;
pub use annotation::*;
pub use design::*;
pub use flow::{FlowChoice, FlowSettings, ParagraphFlow, ReadingLayer, StartRule};

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Document {
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub author: String,
    pub blocks: Vec<Block>,
}

impl Document {
    pub fn outline(&self) -> Vec<OutlineEntry> {
        self.blocks
            .iter()
            .enumerate()
            .filter(|(_, b)| b.kind == BlockKind::Heading)
            .map(|(block, b)| OutlineEntry {
                block,
                byte: 0,
                level: b.level,
                title: b.text.clone(),
                bookmark_only: false,
            })
            .collect()
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum BlockKind {
    #[default]
    Paragraph,
    Heading,
    Verse,
    Lyric,
    Note,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Block {
    pub text: String,
    #[serde(default)]
    pub kind: BlockKind,
    /// Heading depth (1..=6), zero for all other kinds.
    #[serde(default)]
    pub level: u8,
}

impl Block {
    pub fn paragraph(text: impl Into<String>) -> Self {
        Self {
            text: text.into(),
            kind: BlockKind::Paragraph,
            level: 0,
        }
    }

    pub fn heading(level: u8, text: impl Into<String>) -> Self {
        Self {
            text: text.into(),
            kind: BlockKind::Heading,
            level,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct OutlineEntry {
    pub block: usize,
    #[serde(default, skip_serializing_if = "is_zero")]
    pub byte: usize,
    pub level: u8,
    pub title: String,
    /// Editorial landmarks belong in navigation, not the printed contents.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub bookmark_only: bool,
}

fn is_zero(value: &usize) -> bool {
    *value == 0
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SourcePosition {
    pub block: usize,
    /// UTF-8 byte offset within `Document.blocks[block].text`.
    pub byte: usize,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct SourceRange {
    pub block: usize,
    /// Half-open UTF-8 byte range in one block.
    pub start: usize,
    pub end: usize,
}

/// A physical scan index is independent of the printed leaf designation.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Folio {
    pub volume: String,
    pub leaf: String,
    pub verso: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Origin {
    pub block: usize,
    pub scan: Option<u32>,
    pub digest: Option<String>,
    pub folio: Option<Folio>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Plate {
    pub anchor: SourceRange,
    /// Zero means a standalone leaf; otherwise reserve this many columns.
    pub columns: u16,
    pub caption: String,
    pub asset: String,
}

/// Imported links reserve their exact spelling even if the target is missing.
/// A pair ID is local to one manuscript, not the number printed in the book.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct NoteAnchor {
    pub source: SourceRange,
    pub pair: Option<usize>,
    pub definition: bool,
}

/// Candidate spellings shared by XHTML import and the plain-text matcher.
pub fn note_markers(text: &str) -> impl Iterator<Item = std::ops::Range<usize>> + '_ {
    text.match_indices(['[', '(', '〔', '［', '（', '【'])
        .filter_map(|(start, open)| {
            let close = match open {
                "[" => ']',
                "(" => ')',
                "〔" => '〕',
                "［" => '］',
                "（" => '）',
                "【" => '】',
                _ => unreachable!(),
            };
            let rest = &text[start + open.len()..];
            let digits = rest.bytes().take(3).take_while(u8::is_ascii_digit).count();
            if digits == 0 || !rest[digits..].starts_with(close) {
                return None;
            }
            Some(start..start + open.len() + digits + close.len_utf8())
        })
}

/// Hit box on the supplied body page, with the peer in source coordinates.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct NoteLink {
    pub source: SourceRange,
    pub target: SourcePosition,
    pub definition: bool,
    pub x: f32,
    pub y: f32,
    pub width: f32,
    pub height: f32,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Punctuation {
    #[default]
    Original,
    Vermilion,
    Ink,
    Plain,
}

impl Punctuation {
    pub fn dotted(self) -> bool {
        matches!(self, Self::Vermilion | Self::Ink)
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum StopPosition {
    #[default]
    Auto,
    Lower,
    Side,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum QuoteStyle {
    #[default]
    Auto,
    Original,
    Corner,
    Hidden,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum BookMarks {
    #[default]
    Auto,
    Original,
    Wave,
    Hidden,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Digits {
    #[default]
    Original,
    Horizontal,
    Han,
}

fn default_value<T: Default + PartialEq>(value: &T) -> bool {
    *value == T::default()
}

fn default_limit(value: &u8) -> bool {
    *value == 2
}

fn protected(value: &bool) -> bool {
    *value
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default, deny_unknown_fields)]
pub struct LayoutOptions {
    pub columns: u16,
    pub font_size: f32,
    pub punctuation: Punctuation,
    pub half_rail: bool,
    pub smart: bool,
    pub traditional: bool,
    pub omit_copyright: bool,
    /// Distance from the paper edge to the body type area, in points.
    pub top_margin: u8,
    pub bottom_margin: u8,
    /// Fixed cells per ordinary body column; zero keeps proportional flow.
    pub grid_rows: u8,
    /// Suppress inner-page ornament ink without changing its stored style.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub frameless: bool,
    pub black_mouth: bool,
    pub side_double: bool,
    pub single_frame: bool,
    pub hide_fishtails: bool,
    pub title_wave: bool,
    #[serde(skip_serializing_if = "Design::is_default")]
    pub design: Design,
    #[serde(skip_serializing_if = "default_value")]
    pub stop_position: StopPosition,
    #[serde(skip_serializing_if = "default_value")]
    pub full_stops: bool,
    #[serde(skip_serializing_if = "default_value")]
    pub quote_style: QuoteStyle,
    #[serde(skip_serializing_if = "default_value")]
    pub book_marks: BookMarks,
    #[serde(skip_serializing_if = "default_value")]
    pub red_book_wave: bool,
    #[serde(skip_serializing_if = "default_value")]
    pub digits: Digits,
    #[serde(skip_serializing_if = "default_limit")]
    pub digit_limit: u8,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub era_digits: Option<Digits>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub year_digits: Option<Digits>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub volume_digits: Option<Digits>,
    #[serde(skip_serializing_if = "default_value")]
    pub note_digits: Digits,
    #[serde(skip_serializing_if = "protected")]
    pub protect_decimals: bool,
    #[serde(skip_serializing_if = "protected")]
    pub protect_codes: bool,
}

impl Default for LayoutOptions {
    fn default() -> Self {
        Self {
            columns: 11,
            font_size: 29.5,
            punctuation: Punctuation::Original,
            half_rail: false,
            smart: true,
            traditional: false,
            omit_copyright: false,
            top_margin: 65,
            bottom_margin: 65,
            grid_rows: 0,
            frameless: false,
            black_mouth: false,
            side_double: false,
            single_frame: false,
            hide_fishtails: false,
            title_wave: false,
            design: Design::default(),
            stop_position: StopPosition::Auto,
            full_stops: false,
            quote_style: QuoteStyle::Auto,
            book_marks: BookMarks::Auto,
            red_book_wave: false,
            digits: Digits::Original,
            digit_limit: 2,
            era_digits: None,
            year_digits: None,
            volume_digits: None,
            note_digits: Digits::Original,
            protect_decimals: true,
            protect_codes: true,
        }
    }
}

/// (Top, height) in points for the two printed return links, also checked
/// when a finished PDF is reopened. Unruled leaves link the inscriptions only.
pub const RAIL_LINKS: [(f32, f32); 2] = [(155., 183.), (338., 285.)];
pub const FRAMELESS_RAIL_LINKS: [(f32, f32); 2] = [(198., 135.), (350., 240.)];

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Lane {
    Main,
    GlossRight,
    GlossLeft,
}

/// A positioned grapheme, not a platform font glyph ID. x is its horizontal
/// centre, y is its top. Invisible text still participates in reading order.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Glyph {
    pub text: String,
    /// Optional printed substitution, never used as a manuscript coordinate.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub display: Option<String>,
    pub source: SourceRange,
    pub column: u16,
    pub x: f32,
    pub y: f32,
    pub advance: f32,
    pub font_size: f32,
    pub kind: BlockKind,
    pub lane: Lane,
    /// Prefer the InkWood face independently of the mark's colour.
    #[serde(default)]
    pub wood: bool,
    /// Use the prepared outline as-is instead of the usual clockwise turn.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub upright: bool,
    pub vermilion: bool,
    pub hidden: bool,
    pub wave: bool,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub red_wave: bool,
    /// A logical source digit may print a numeral and its place unit.
    #[serde(default, skip_serializing_if = "default_value")]
    pub figure: Digits,
    #[serde(default, skip_serializing_if = "default_value")]
    pub side_stop: bool,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub name_line: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub color: Option<u32>,
}

/// An editorial seal. Its glyphs are ornaments, not extra manuscript text.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Stamp {
    pub x: f32,
    pub y: f32,
    pub width: f32,
    pub height: f32,
    pub stroke_width: f32,
    pub glyphs: Vec<Glyph>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct PlacedPlate {
    pub plate: Plate,
    pub from_column: u16,
    pub span: u16,
    pub x: f32,
    pub y: f32,
    pub width: f32,
    pub height: f32,
    pub caption_x: f32,
    pub caption_y: f32,
    pub caption_size: f32,
}

impl PlacedPlate {
    pub fn spans_rule(&self, boundary: u16) -> bool {
        self.from_column < boundary && boundary < self.from_column + self.span
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Page {
    pub index: usize,
    pub width: f32,
    pub height: f32,
    pub glyphs: Vec<Glyph>,
    /// Positioned during composition, delivered separately in AnnotationLayer.
    #[serde(skip)]
    pub flow_ink: Vec<Glyph>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub plates: Vec<PlacedPlate>,
}

impl Page {
    pub fn shift_columns(&mut self, shift: f32) {
        for glyph in self.glyphs.iter_mut().chain(&mut self.flow_ink) {
            glyph.x += shift;
        }
        for plate in &mut self.plates {
            plate.x += shift;
            plate.caption_x += shift;
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct LayoutProgress {
    pub ready_pages: usize,
    pub total_pages: Option<usize>,
}
