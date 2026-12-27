//! Ornament geometry is separate from the text coordinates supplied by layout.

use crate::{BookLink, BookPart};
use moye_model::{EarPosition, EarStyle, FishStyle, Glyph, LayoutOptions, Page, PlacedPlate};
use serde::Serialize;

pub(super) type Point = (f32, f32);

#[derive(Default, Debug, Serialize)]
pub struct Frame {
    pub rules: Vec<(Point, Point, f32, u32)>,
    pub fish: Vec<[Point; 5]>,
    pub boxes: Vec<(f32, f32, f32, f32, f32, u32)>,
    #[serde(skip)]
    targets: Vec<[Point; 5]>,
}

impl Frame {
    pub fn neighbors(&self, page: &Page, has_next: bool) -> Vec<BookLink> {
        let targets = [
            page.index.checked_sub(1),
            has_next.then_some(page.index + 1),
        ];
        self.targets
            .iter()
            .zip(targets)
            .filter_map(|(fish, index)| {
                let (x1, y1) = fish[0];
                let (x2, y2) = (fish[1].0, fish[3].1);
                let x = x1.min(x2).max(0.0);
                Some(BookLink {
                    x,
                    y: y1.min(y2),
                    width: x1.max(x2).min(page.width) - x,
                    height: (y2 - y1).abs(),
                    part: BookPart::Body,
                    index: index?,
                })
            })
            .collect()
    }

    pub fn panel(&mut self, x: f32, y: f32, w: f32, h: f32, style: EarStyle, ink: u32) {
        if style == EarStyle::None {
            return;
        }
        self.boxes.push((
            x,
            y,
            w,
            h,
            if style == EarStyle::Dark { 0. } else { 1. },
            ink,
        ));
        if style == EarStyle::Double {
            self.boxes.push((x + 2., y + 2., w - 4., h - 4., 0.55, ink));
        }
    }

    pub fn ear(
        &mut self,
        layout: LayoutOptions,
        verso: bool,
        part: BookPart,
        text: &mut Vec<Glyph>,
    ) {
        let d = layout.design;
        if part != BookPart::Body || d.ear == EarStyle::None || d.ear_text.trim().is_empty() {
            return;
        }
        let left = if layout.half_rail {
            verso
        } else {
            matches!(
                d.ear_position,
                EarPosition::LeftTop | EarPosition::LeftBottom
            )
        };
        let top = matches!(d.ear_position, EarPosition::LeftTop | EarPosition::RightTop);
        let w = if layout.half_rail { 25. } else { 16. };
        let x = if layout.half_rail {
            if left {
                42.
            } else {
                550. - 42. - w
            }
        } else if left {
            2.
        } else {
            550. - 2. - w
        };
        let size = w - if d.ear == EarStyle::Double { 6. } else { 4. };
        let h = d.ear_text.chars().count() as f32 * size * 1.035 + 12.;
        let y = if top {
            f32::from(layout.top_margin) + 15.
        } else {
            778. - f32::from(layout.bottom_margin) - h - 15.
        };
        self.panel(x, y, w, h, d.ear, 0x262626);
        let start = text.len();
        crate::cover::inscription(text, &d.ear_text, 0, x + w / 2., y + 6., size, h - 12.);
        if d.ear == EarStyle::Dark {
            for glyph in &mut text[start..] {
                glyph.color = Some(0xffffff);
            }
        }
    }
}

pub(super) fn frame(page: &Page, options: LayoutOptions, verso: bool, part: BookPart) -> Frame {
    frame_with_plates(page, options, verso, part, &page.plates)
}

pub(super) fn frame_with_plates(
    page: &Page,
    options: LayoutOptions,
    verso: bool,
    part: BookPart,
    plates: &[PlacedPlate],
) -> Frame {
    let d = options.design;
    if options.frameless || d.no_frame && d.no_rules {
        return Frame::default();
    }
    let spine = !d.no_rail && !d.no_frame && !d.no_rules;
    // Half-rail pages cut the frame on the spine axis. Only rules are reflected.
    let x = |v: f32| match (options.half_rail, verso) {
        (false, _) => v,
        (true, false) => v - 49.75,
        _ => page.width + 49.75 - v,
    };
    let mut rules = Vec::with_capacity(8 + usize::from(options.columns));
    // The printed contents has fixed folio and link rectangles in edition v1.
    let (top, bottom) = if part == BookPart::Body {
        (
            f32::from(options.top_margin) - 9.0,
            page.height - f32::from(options.bottom_margin) + 9.0,
        )
    } else {
        (56.0, page.height - 56.0)
    };
    for (left, outset, weight, color) in [
        (21.5, 5.0, d.outer_width, d.outer_ink),
        (26.5, 0.0, d.inner_width, d.inner_ink),
    ] {
        if d.no_frame || options.single_frame && outset != 0.0 {
            continue;
        }
        let weight = f32::from(weight) / 100.;
        let color = color.rgb(100);
        let (a, b) = (x(left), x(page.width - left));
        let vertical_outset = if options.side_double { 0.0 } else { outset };
        let (top, bottom) = (top - vertical_outset, bottom + vertical_outset);
        if !options.side_double || outset == 0.0 {
            let (left, right) = if options.side_double {
                (x(21.5), x(page.width - 21.5))
            } else {
                (a, b)
            };
            rules.extend([
                ((left, top), (right, top), weight, color),
                ((left, bottom), (right, bottom), weight, color),
            ]);
        }
        rules.extend([
            ((a, top), (a, bottom), weight, color),
            ((b, top), (b, bottom), weight, color),
        ]);
    }
    if spine && options.black_mouth {
        let center = x(49.75);
        let width = if d.thin_mouth { 4. } else { 14. };
        rules.extend([
            ((center, top), (center, 155.5), width, 0x262626),
            (
                (center, page.height - 155.5),
                (center, bottom),
                width,
                0x262626,
            ),
        ]);
    }
    let width = (page.width - 99.0) / f32::from(options.columns);
    for i in 0..options.columns {
        if d.no_rules || i == 0 && !spine {
            continue;
        }
        let boundary = if options.half_rail && verso {
            i
        } else {
            options.columns - i
        };
        if plates.iter().any(|p| p.spans_rule(boundary)) {
            continue;
        }
        let v = x(72.5 + width * f32::from(i));
        rules.push((
            (v, top),
            (v, bottom),
            f32::from(d.rule_width) / 100.,
            d.rule_ink.rgb(d.strength),
        ));
    }
    let fish = |y: f32, sign: f32| {
        [
            (x(27.0), y),
            (x(72.5), y),
            (x(72.5), y + 9.0 * sign),
            (x(49.75), y + 24.0 * sign),
            (x(27.0), y + 9.0 * sign),
        ]
    };
    let mut frame = Frame {
        rules,
        ..Default::default()
    };
    if spine && !options.hide_fishtails {
        for (y, sign) in [(155.5, 1.), (page.height - 155.5, -1.)] {
            if sign < 0. && d.single_fish {
                break;
            }
            let shape = fish(y, sign);
            frame.targets.push(shape);
            if d.fish == FishStyle::White {
                for off in [0., -4.] {
                    for (a, b) in [(2, 3), (3, 4)] {
                        let at = |n: usize| (shape[n].0, shape[n].1 + off * sign);
                        frame.rules.push((at(a), at(b), 1.3, 0x262626));
                    }
                    frame.rules.push((
                        (x(27.), y - off * sign),
                        (x(72.5), y - off * sign),
                        1.,
                        0x262626,
                    ));
                }
            } else {
                frame.fish.push(shape);
                if d.fish == FishStyle::Flower {
                    for (dx, dy, w, h) in [
                        (0., 7., 3., 9.),
                        (-6., 7., 5., 3.),
                        (6., 7., 5., 3.),
                        (0., 15., 2., 2.),
                    ] {
                        frame.boxes.push((
                            x(49.75 + dx) - w / 2.,
                            y + dy * sign - h / 2.,
                            w,
                            h,
                            0.,
                            0xfffdf5,
                        ));
                    }
                }
            }
        }
    }
    frame
}

pub(super) fn name_line(g: &Glyph) -> (Point, Point) {
    // Leave an existing title or book wave on the left.
    let x = g.x + if g.wave { 0.53 } else { -0.53 } * g.font_size;
    ((x, g.y), (x, g.y + g.advance))
}

pub(super) fn wave(g: &Glyph) -> impl Iterator<Item = [Point; 4]> {
    let x = g.x - g.font_size * 0.554;
    let count = (4.0 * g.advance / g.font_size).round().max(1.0) as usize;
    let step = g.advance / count as f32;
    let size = g.font_size;
    let top = g.y;
    (0..count).map(move |i| {
        let y = top + i as f32 * step;
        let cx = x + if i % 2 == 0 { 1.0 } else { -1.0 } * 0.064 * size * 2.0 / 3.0;
        [
            (x, y),
            (cx, y + step / 3.0),
            (cx, y + step * 2.0 / 3.0),
            (x, y + step),
        ]
    })
}
