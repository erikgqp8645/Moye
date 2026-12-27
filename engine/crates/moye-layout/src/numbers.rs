use crate::{study, typography::ideograph, LayoutSession};
use moye_model::{Digits, LayoutOptions, SourceRange};
use std::ops::Range;
use unicode_segmentation::UnicodeSegmentation;

pub(super) struct Run {
    pub span: Range<usize>,
    pub mode: Digits,
    by_digit: bool,
}

impl Run {
    pub fn han(&self, text: &str) -> String {
        let digits = &text[self.span.clone()];
        if self.by_digit || digits.starts_with('0') && digits.len() > 1 {
            const YEAR: [char; 10] = ['〇', '一', '二', '三', '四', '五', '六', '七', '八', '九'];
            digits.bytes().map(|b| YEAR[(b - b'0') as usize]).collect()
        } else {
            study::numeral(digits)
        }
    }
}

fn code_char(c: char) -> bool {
    c.is_alphanumeric() && !ideograph(c) && c != '〇'
        || matches!(
            c,
            '_' | '@' | '#' | '/' | '\\' | '=' | '%' | '％' | '&' | '~'
        )
}

fn attached(mut side: impl Iterator<Item = char>, options: LayoutOptions) -> bool {
    let Some(c) = side.next() else { return false };
    if matches!(c, '.' | '．') {
        let Some(next) = side.next() else {
            return false;
        };
        return if next.is_ascii_digit() {
            options.protect_decimals
                || side
                    .find(|c| !c.is_ascii_digit())
                    .is_some_and(|x| code_char(x) || x == '.')
        } else {
            code_char(next)
        };
    }
    code_char(c)
        || matches!(c, '-' | '－' | ':' | '：' | '+' | ',' | '–' | '—')
            && side.next().is_some_and(code_char)
}

fn mode(left: &str, digits: &str, right: &str, options: LayoutOptions) -> (Digits, bool) {
    let bracketed = [
        ('【', '】'),
        ('〔', '〕'),
        ('（', '）'),
        ('(', ')'),
        ('[', ']'),
        ('［', '］'),
    ]
    .into_iter()
    .any(|(a, b)| left.ends_with(a) && right.starts_with(b));
    if bracketed {
        return (options.note_digits, false);
    }
    if attached(left.chars().rev(), options)
        || attached(right.chars(), options)
        || left.ends_with(['.', '．']) && right.starts_with(['.', '．'])
        || options.protect_codes && digits.len() > 1 && digits.starts_with('0')
    {
        return (Digits::Original, false);
    }
    let calendar = right.starts_with('年')
        && (digits.len() >= 3 || left.ends_with("公元") || left.ends_with("西元"));
    let selected = if calendar {
        options
            .year_digits
            .or((options.digits == Digits::Horizontal).then_some(Digits::Original))
    } else if right.starts_with('年') {
        options.era_digits
    } else if right.starts_with('卷')
        || left.ends_with('卷')
        || left.ends_with("卷之")
        || left.ends_with("卷第")
    {
        options.volume_digits
    } else if options.protect_codes
        && (["编号", "編號", "版本", "第"]
            .iter()
            .any(|prefix| left.ends_with(prefix))
            || right.starts_with(['号', '號', ']', '］']))
    {
        Some(Digits::Original)
    } else {
        None
    };
    (selected.unwrap_or(options.digits), calendar)
}

/// Classify complete runs before a column (or an explicit break) can cut a
/// decimal, identifier or long number into a misleading two-digit fragment.
pub(super) fn scan(layout: &LayoutSession, block: usize) -> Vec<Run> {
    let options = layout.options;
    if layout.contents
        || options.digits == Digits::Original
            && options.era_digits.is_none()
            && options.year_digits.is_none()
            && options.volume_digits.is_none()
            && options.note_digits == Digits::Original
    {
        return Vec::new();
    }
    let text = &layout.document.blocks[block].text;
    let mut runs = Vec::new();
    let mut end = 0;
    for (start, _) in text.match_indices(|c: char| c.is_ascii_digit()) {
        if start < end {
            continue;
        }
        let right = text[start..].trim_start_matches(|c: char| c.is_ascii_digit());
        end = text.len() - right.len();
        let raw = &text[start..end];
        if raw.len() > 4 || text[end - 1..].graphemes(true).next().unwrap().len() != 1 {
            continue;
        }
        let (mode, calendar) = mode(&text[..start], raw, right, options);
        if mode == Digits::Original
            || mode == Digits::Horizontal
                && !(2..=options.digit_limit as usize).contains(&raw.len())
        {
            continue;
        }
        if !layout.note_anchors.is_empty() {
            let source = layout.source_range(SourceRange { block, start, end });
            let i = layout.note_anchors.partition_point(|a| {
                (a.source.block, a.source.end) <= (source.block, source.start)
            });
            if layout
                .note_anchors
                .get(i)
                .is_some_and(|a| a.source.block == source.block && a.source.start < source.end)
            {
                continue;
            }
        }
        runs.push(Run {
            span: start..end,
            mode,
            by_digit: calendar
                || text[..start]
                    .strip_suffix(['.', '．'])
                    .is_some_and(|left| left.ends_with(|c: char| c.is_ascii_digit())),
        });
    }
    runs
}
