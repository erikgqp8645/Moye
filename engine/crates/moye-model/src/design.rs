use arrayvec::ArrayString;
use serde::{Deserialize, Serialize};

macro_rules! choices {
    ($name:ident: $first:ident $(, $item:ident)*) => {
        #[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
        #[serde(rename_all = "snake_case")]
        pub enum $name { #[default] $first, $($item),* }
    };
}

choices!(BodyFace: Kai, Ming, Wenkai, Zhuque, Serif, Hei);
choices!(RuleInk: Ink, Pale, Red);
choices!(FishStyle: Black, White, Flower);
choices!(RailTitle: Auto, Custom, Hidden);
choices!(RailSubtitle: Auto, Volume, Chapter, Hidden);
choices!(FolioStyle: Chinese, Capitals, Arabic, Hidden);
choices!(EarStyle: None, Single, Double, Dark);
choices!(EarPosition: LeftTop, LeftBottom, RightTop, RightBottom);
choices!(Opener: None, Inner, Title);
choices!(Ending: None, BookVolume, Volume, Book);
choices!(Colophon: None, Single, Double);

impl RuleInk {
    pub fn rgb(self, strength: u8) -> u32 {
        let base: u32 = match self {
            Self::Ink => 0x262626,
            Self::Pale => 0x99958d,
            Self::Red => 0xbb3c2c,
        };
        let channel = |n: u32| 255u32 - (255 - ((base >> n) & 255)) * u32::from(strength) / 100;
        channel(16) << 16 | channel(8) << 8 | channel(0)
    }
}

/// Zero inherits the historical size. Otherwise each value is a percentage
/// of the body or an absolute size in tenths of a point.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default, deny_unknown_fields)]
pub struct TypeScale {
    pub absolute: bool,
    pub volume: u16,
    pub chapter: u16,
    pub byline: u16,
    pub gloss: u16,
    pub rail: u16,
    pub gloss_face: Option<BodyFace>,
}

impl TypeScale {
    pub fn size(self, setting: u16, body: f32, inherited: f32) -> f32 {
        if setting == 0 {
            inherited
        } else if self.absolute {
            f32::from(setting) / 10.
        } else {
            body * f32::from(setting) / 100.
        }
    }
}

/// Kept bounded so an options value can be copied without sharing a mutable
/// manuscript buffer. Stroke widths are hundredths of a point.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default, deny_unknown_fields)]
pub struct Design {
    pub no_frame: bool,
    pub no_rules: bool,
    pub outer_ink: RuleInk,
    pub inner_ink: RuleInk,
    pub rule_ink: RuleInk,
    pub outer_width: u16,
    pub inner_width: u16,
    pub rule_width: u16,
    pub strength: u8,
    pub no_rail: bool,
    pub thin_mouth: bool,
    pub single_fish: bool,
    pub fish: FishStyle,
    pub ear: EarStyle,
    pub ear_text: ArrayString<32>,
    pub ear_position: EarPosition,
    pub title: RailTitle,
    pub custom_title: ArrayString<128>,
    pub subtitle: RailSubtitle,
    pub folio: FolioStyle,
    pub start: u16,
    pub restart: bool,
    pub signature: ArrayString<48>,
    pub above: bool,
    pub sizes: TypeScale,
    pub opener: Opener,
    pub ending: Ending,
    pub gap: u8,
    pub credit: ArrayString<72>,
    pub seal: ArrayString<24>,
    pub intaglio: bool,
    pub colophon: Colophon,
    pub new_leaf: bool,
}

impl Default for Design {
    fn default() -> Self {
        Self {
            no_frame: false,
            no_rules: false,
            outer_ink: RuleInk::Ink,
            inner_ink: RuleInk::Ink,
            rule_ink: RuleInk::Ink,
            outer_width: 300,
            inner_width: 100,
            rule_width: 45,
            strength: 100,
            no_rail: false,
            thin_mouth: false,
            single_fish: false,
            fish: FishStyle::Black,
            ear: EarStyle::None,
            ear_text: ArrayString::new(),
            ear_position: EarPosition::LeftTop,
            title: RailTitle::Auto,
            custom_title: ArrayString::new(),
            subtitle: RailSubtitle::Auto,
            folio: FolioStyle::Chinese,
            start: 1,
            restart: false,
            signature: ArrayString::new(),
            above: false,
            sizes: TypeScale::default(),
            opener: Opener::None,
            ending: Ending::None,
            gap: 0,
            credit: ArrayString::new(),
            seal: ArrayString::new(),
            intaglio: false,
            colophon: Colophon::None,
            new_leaf: false,
        }
    }
}

impl Design {
    pub fn is_default(&self) -> bool {
        *self == Self::default()
    }

    pub fn valid(&self) -> bool {
        let s = self.sizes;
        (10..=500).contains(&self.outer_width)
            && (10..=300).contains(&self.inner_width)
            && (5..=200).contains(&self.rule_width)
            && (1..=100).contains(&self.strength)
            && (1..=9999).contains(&self.start)
            && self.gap <= 2
            && [s.volume, s.chapter, s.byline, s.gloss, s.rail]
                .into_iter()
                .all(|v| {
                    v == 0
                        || if s.absolute {
                            (60..=540).contains(&v)
                        } else {
                            (20..=200).contains(&v)
                        }
                })
            && [
                self.custom_title.as_str(),
                self.ear_text.as_str(),
                self.signature.as_str(),
                self.credit.as_str(),
                self.seal.as_str(),
            ]
            .iter()
            .all(|s| {
                !s.contains(char::is_control)
                    && !s.contains(['\u{2028}', '\u{2029}', '\u{fffe}', '\u{ffff}'])
            })
            && (self.title != RailTitle::Custom || !self.custom_title.trim().is_empty())
    }

    pub fn has_inserts(&self) -> bool {
        self.opener != Opener::None
            || self.ending != Ending::None
            || !self.credit.is_empty()
            || !self.seal.is_empty()
            || self.colophon != Colophon::None
    }
}
