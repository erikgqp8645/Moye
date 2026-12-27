//! Furniture is drawn separately, never inserted into the searchable document.
use crate::book::number;
use crate::cover::{inscription, rail_titles};
use crate::drawing::Frame;
use moye_layout::{Insert, LayoutSession};
use moye_model::{
    Colophon, EarStyle, Ending, FolioStyle, Glyph, LayoutOptions, Opener, RailSubtitle, RailTitle,
};
use unicode_segmentation::UnicodeSegmentation;

fn short(text: &str, length: usize) -> String {
    let mut chars = text.graphemes(true);
    let mut label = chars.by_ref().take(length).collect::<String>();
    if chars.next().is_some() {
        label.push('…');
    }
    label
}

pub(super) fn section<'a>(session: &'a LayoutSession, index: usize, fallback: &'a str) -> &'a str {
    match session.options().design.subtitle {
        RailSubtitle::Volume => session.volume_title(index),
        RailSubtitle::Chapter => session.chapter_title(index),
        RailSubtitle::Hidden => "",
        RailSubtitle::Auto => fallback,
    }
}

pub(super) fn titles(
    glyphs: &mut Vec<Glyph>,
    layout: LayoutOptions,
    title: &str,
    section: &str,
    center: f32,
) {
    let d = layout.design;
    let name = match d.title {
        RailTitle::Auto => title,
        RailTitle::Custom => &d.custom_title,
        RailTitle::Hidden => "",
    };
    rail_titles(
        glyphs,
        layout,
        name,
        if d.subtitle == RailSubtitle::Hidden {
            ""
        } else {
            section
        },
        center,
    );
}

pub(super) fn folio(
    glyphs: &mut Vec<Glyph>,
    layout: LayoutOptions,
    center: f32,
    index: usize,
    print: bool,
) {
    let d = layout.design;
    let n = index - 1 + usize::from(d.start);
    let value = match d.folio {
        FolioStyle::Chinese => number(n),
        FolioStyle::Capitals => number(n)
            .chars()
            .map(|c| match c {
                '〇' => '零',
                '一' => '壹',
                '二' => '貳',
                '三' => '參',
                '四' => '肆',
                '五' => '伍',
                '六' => '陸',
                '七' => '柒',
                '八' => '捌',
                '九' => '玖',
                '十' => '拾',
                other => other,
            })
            .collect(),
        FolioStyle::Arabic => n.to_string(),
        FolioStyle::Hidden => String::new(),
    };
    let y = if print { 530. } else { 516. };
    let size = if print { 14. } else { 13. };
    if d.signature.is_empty() {
        if !value.is_empty() {
            inscription(
                glyphs,
                &value,
                if print { 3 } else { 2 },
                center,
                y,
                size,
                74.,
            );
        }
        return;
    }
    let (first, last) = if d.above {
        (d.signature.as_str(), value.as_str())
    } else {
        (value.as_str(), d.signature.as_str())
    };
    for (i, s) in [first, last].iter().enumerate() {
        if !s.is_empty() {
            inscription(glyphs, s, 4 + i, center, y + 36. * i as f32, 12., 34.);
        }
    }
}

pub(super) fn matter(
    session: &LayoutSession,
    index: usize,
    title: &str,
    layout: LayoutOptions,
    verso: bool,
    dx: f32,
    frame: &mut Frame,
    glyphs: &mut Vec<Glyph>,
) -> Option<&'static str> {
    let insert = session.insert(index)?;
    let d = layout.design;
    let volume = short(session.volume_title(index), 18);
    let name = short(title, 24);
    let right = dx
        + if !layout.half_rail {
            523.5
        } else if verso {
            527.25
        } else {
            473.75
        };
    let center = right - 225.5;
    let y = f32::from(layout.top_margin);
    let height = 778. - y - f32::from(layout.bottom_margin);
    let ink = 0x262626;
    let red = 0xb83224;
    let marker = match insert {
        Insert::Padding => "卷间空面",
        Insert::Opening | Insert::Colophon => {
            let opening = insert == Insert::Opening;
            let panel = if opening {
                if d.opener == Opener::Inner {
                    EarStyle::Double
                } else {
                    EarStyle::None
                }
            } else {
                match d.colophon {
                    Colophon::Single => EarStyle::Single,
                    Colophon::Double => EarStyle::Double,
                    Colophon::None => EarStyle::None,
                }
            };
            let base = y + height * 0.13;
            let h = height * 0.74;
            frame.panel(center - 134., base, 268., h, panel, ink);
            inscription(
                glyphs,
                &name,
                0,
                center,
                base + 36.,
                if opening { 43. } else { 32. },
                h - 72.,
            );
            if !volume.is_empty() {
                inscription(glyphs, &volume, 1, center + 85., base + 36., 22., h - 72.);
            }
            let author = if opening || d.credit.is_empty() {
                short(&session.document().author, 20)
            } else {
                short(&d.credit, 20)
            };
            if !author.is_empty() {
                inscription(
                    glyphs,
                    &author,
                    2,
                    center - 85.,
                    base + h * 0.39,
                    18.,
                    h * 0.5,
                );
            }
            if opening {
                if d.opener == Opener::Inner {
                    "卷首内封"
                } else {
                    "书名页"
                }
            } else {
                "卷末牌记"
            }
        }
        Insert::Ending { column } => {
            let step = 451. / f32::from(layout.columns);
            let sign = !d.credit.is_empty() || !d.seal.is_empty();
            let text = match d.ending {
                Ending::BookVolume => format!("{name}{volume}終"),
                Ending::Volume if !volume.is_empty() => format!("{volume}終"),
                Ending::Volume | Ending::Book => format!("{name}終"),
                Ending::None => String::new(),
            };
            let (x, sign_x) = if column == 0 {
                (
                    center + if sign { 35. } else { 0. },
                    center - if text.is_empty() { 0. } else { 35. },
                )
            } else {
                let x = right - (f32::from(column) + 0.5) * step;
                (x, x - if text.is_empty() { 0. } else { step })
            };
            if !text.is_empty() {
                inscription(
                    glyphs,
                    &text,
                    0,
                    x,
                    y + height * 0.2,
                    layout.font_size.min(step * 0.9),
                    height * 0.72,
                );
            }
            if !d.credit.is_empty() {
                inscription(
                    glyphs,
                    &d.credit,
                    1,
                    sign_x,
                    y + height * 0.42,
                    18_f32.min(step * 0.8),
                    height * 0.29,
                );
            }
            if !d.seal.is_empty() {
                let w = step.min(33.) - 4.;
                let h = (d.seal.graphemes(true).count() as f32 * (w - 6.) * 1.035 + 8.)
                    .min(height * 0.2);
                let top = y + height * 0.75;
                frame.panel(
                    sign_x - w / 2.,
                    top,
                    w,
                    h,
                    if d.intaglio {
                        EarStyle::Dark
                    } else {
                        EarStyle::Single
                    },
                    red,
                );
                let from = glyphs.len();
                inscription(glyphs, &d.seal, 2, sign_x, top + 4., w - 6., h - 8.);
                for glyph in &mut glyphs[from..] {
                    glyph.color = Some(if d.intaglio { 0xffffff } else { red });
                }
            }
            "卷尾题"
        }
    };
    if insert.separate() {
        // A title plate replaces only its half of the column grid.
        frame
            .rules
            .retain(|&((x, _), (u, _), _, _)| x != u || x <= right - 451. || x >= right);
    }
    Some(marker)
}
