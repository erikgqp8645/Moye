//! Suspect manuscript spans, never edits or a second printed text.
use super::{boundary, LayoutError, LayoutSession, SourcePosition, SourceRange, TextMatch};
use crate::{markup::Markup, typography::ideograph};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ProofKind {
    Width,
    Repeated,
    Number,
    Unpaired,
}

pub struct ProofItem<'a> {
    pub hit: TextMatch<'a>,
    pub kind: ProofKind,
    pub suggestion: Option<char>,
    pub page: Option<usize>,
}

pub struct ProofBatch<'a> {
    pub items: Vec<ProofItem<'a>>,
    pub next: Option<SourcePosition>,
}

fn stop(c: char) -> Option<char> {
    Some(match c {
        ',' | '，' => '，',
        '.' | '｡' | '。' => '。',
        ';' | '；' => '；',
        ':' | '：' => '：',
        '?' | '？' => '？',
        '!' | '！' => '！',
        '､' | '、' => '、',
        _ => return None,
    })
}

fn digit(c: char) -> bool {
    c.is_ascii_digit() || matches!(c, '０'..='９')
}

fn word(c: char) -> bool {
    c.is_ascii_alphanumeric() || matches!(c, '０'..='９' | 'Ａ'..='Ｚ' | 'ａ'..='ｚ')
}

fn digit_width(c: char, ascii: bool) -> char {
    match (c.is_ascii(), ascii) {
        (true, false) => char::from_u32(c as u32 + 0xfee0).unwrap(),
        (false, true) => char::from_u32(c as u32 - 0xfee0).unwrap(),
        _ => c,
    }
}

fn number(text: &str, start: usize, end: usize) -> Option<(usize, usize, ProofKind, char)> {
    let left = &text[..start];
    let right = &text[end..];
    let connected = |c: char| ".,:/@-_+#?=&%［[］]".contains(c);
    if left.ends_with(connected) || right.starts_with(connected) {
        return None;
    }
    let mut first = None;
    let mut odd = None;
    let mut mixed = None;
    for (at, c) in text[start..end].char_indices() {
        if digit(c) {
            let ascii = *first.get_or_insert(c.is_ascii());
            if ascii != c.is_ascii() && mixed.is_none() {
                mixed = Some((
                    start + at,
                    start + at + c.len_utf8(),
                    ProofKind::Width,
                    digit_width(c, ascii),
                ));
            }
        } else {
            let d = match c {
                'O' | 'o' | 'Ｏ' => '0',
                'I' | 'l' | 'Ｉ' => '1',
                'S' | 'Ｓ' => '5',
                'B' | 'Ｂ' => '8',
                _ => return None,
            };
            if odd
                .replace((start + at, start + at + c.len_utf8(), d))
                .is_some()
            {
                return None;
            }
        }
    }
    let ascii = first?;
    if let Some((a, b, d)) = odd {
        if !(a > start && b < end
            || right.starts_with(|c| "年月日時时刻卷篇章册冊頁页里尺寸歲岁人號号".contains(c)))
        {
            return None;
        }
        return Some((a, b, ProofKind::Number, digit_width(d, ascii)));
    }
    mixed
}

fn link_len(text: &str, c: char) -> Option<usize> {
    if c == '[' {
        // The parenthesized destination is already protected as a paired span.
        let end = 1 + text[1..].find(['[', ']'])?;
        return text[end..].starts_with("](").then_some(end + 1);
    }
    if !matches!(c, 'h' | 'H' | 'w' | 'W' | 'f' | 'F' | 'm' | 'M') {
        return None;
    }
    if !["https://", "http://", "ftp://", "www.", "mailto:"]
        .iter()
        .any(|prefix| {
            text.get(..prefix.len())
                .is_some_and(|s| s.eq_ignore_ascii_case(prefix))
        })
    {
        return None;
    }
    Some(
        text.find(|c: char| {
            c.is_whitespace() || "<>\"，。！？；、：「」『』“”《》【】（）〔〕".contains(c)
        })
        .unwrap_or(text.len()),
    )
}

// Keep paired editorial glosses opaque, including their internal punctuation.
// Delimiters outside them must nest, not merely balance in number.
fn unpaired(text: &str, markup: Option<&Markup>) -> Vec<usize> {
    let mut stack = Vec::new();
    let mut unmatched = Vec::new();
    let mut skip = 0;
    for (at, c) in text.char_indices() {
        if at < skip || markup.is_some_and(|m| m.in_note(at)) {
            continue;
        }
        if let Some(len) = link_len(&text[at..], c) {
            skip = at + len;
            continue;
        }
        let close = match c {
            '「' => '」',
            '『' => '』',
            '“' => '”',
            '‘' => '’',
            '《' => '》',
            '〈' => '〉',
            '【' => '】',
            '〔' => '〕',
            '（' => '）',
            '(' => ')',
            '[' => ']',
            '［' => '］',
            '’' | '\'' | '＇'
                if text[..at].ends_with(|p: char| p.is_ascii_alphanumeric())
                    && text[at + c.len_utf8()..]
                        .starts_with(|p: char| p.is_ascii_alphanumeric()) =>
            {
                continue
            }
            '"' | '＂' | '\'' | '＇' if !stack.last().is_some_and(|&(_, q)| q == c) => c,
            '」' | '』' | '”' | '’' | '》' | '〉' | '】' | '〕' | '）' | ')' | ']' | '］' | '"'
            | '＂' | '\'' | '＇' => {
                if stack.last().is_some_and(|&(_, q)| q == c) {
                    stack.pop();
                } else {
                    unmatched.push(at);
                }
                continue;
            }
            _ => continue,
        };
        stack.push((at, close));
    }
    unmatched.extend(stack.into_iter().map(|(at, _)| at));
    unmatched.sort_unstable();
    unmatched
}

impl LayoutSession {
    /// Resume at the first unread original byte. Finish a paragraph before
    /// yielding on the byte budget so its pairs never depend on a page break.
    pub fn proofread(&self, from: Option<SourcePosition>) -> Result<ProofBatch<'_>, LayoutError> {
        let blocks = &self.source_document().blocks;
        let from = from.unwrap_or_default();
        let first = &blocks
            .get(from.block)
            .ok_or(LayoutError::InvalidSource)?
            .text;
        if from.byte >= first.len()
            || !first.is_char_boundary(from.byte)
            || !boundary(first, from.byte)
        {
            return Err(LayoutError::InvalidSource);
        }
        let mut items = Vec::new();
        let mut bytes = 0;
        for (block, raw) in blocks.iter().enumerate().skip(from.block) {
            if self.search_hidden(block) {
                continue;
            }
            let text = &raw.text;
            let mut at = if block == from.block { from.byte } else { 0 };
            if bytes >= 512 * 1024 || items.len() >= 256 {
                return Ok(ProofBatch {
                    items,
                    next: Some(SourcePosition { block, byte: at }),
                });
            }
            bytes += text.len() - at;
            let markup = Markup::scan(raw, Default::default(), &[], false, true);
            let mut unmatched = None;
            while at < text.len() {
                let start = at;
                let rest = &text[at..];
                let c = rest.chars().next().unwrap();
                at += c.len_utf8();
                if markup.as_ref().is_some_and(|m| m.in_note(start)) {
                    continue;
                }
                if let Some(len) = link_len(rest, c) {
                    at = start + len;
                    continue;
                }
                let candidate = if let Some(full) = stop(c) {
                    let tail = rest.trim_start_matches(|p| stop(p) == Some(full));
                    at = text.len() - tail.len();
                    let left = &text[..start];
                    let chinese = |p| ideograph(p) || "」』”’）】〕》〉".contains(p);
                    let run = &text[start..at];
                    if full == '。' && run.chars().take(3).count() == 3
                        || matches!(full, '！' | '？')
                            && (run.len() > c.len_utf8()
                                || left.ends_with(['!', '?', '！', '？'])
                                || tail.starts_with(['!', '?', '！', '？']))
                    {
                        continue;
                    }
                    if run.len() > c.len_utf8() {
                        if c.is_ascii() && !left.ends_with(chinese) && !tail.starts_with(ideograph)
                        {
                            continue;
                        }
                        let end = run.char_indices().nth(128).map_or(at, |(i, _)| start + i);
                        (start, end, ProofKind::Repeated, Some(full))
                    } else if c != full
                        && (left.ends_with(chinese)
                            || tail.starts_with(ideograph)
                                && !left.ends_with(|p: char| p.is_ascii_alphanumeric()))
                    {
                        (start, at, ProofKind::Width, Some(full))
                    } else {
                        continue;
                    }
                } else if word(c) {
                    let tail = rest.trim_start_matches(word);
                    at = text.len() - tail.len();
                    let Some((a, b, kind, d)) = number(text, start, at) else {
                        continue;
                    };
                    (a, b, kind, Some(d))
                } else if !ideograph(c)
                    && !c.is_whitespace()
                    && unmatched
                        .get_or_insert_with(|| unpaired(text, markup.as_deref()))
                        .binary_search(&start)
                        .is_ok()
                {
                    (start, at, ProofKind::Unpaired, None)
                } else {
                    continue;
                };
                let (a, end, kind, suggestion) = candidate;
                if !boundary(text, a) || !boundary(text, end) {
                    continue;
                }
                let hit = self.text_match(SourceRange {
                    block,
                    start: a,
                    end,
                });
                if hit.protected {
                    continue;
                }
                if items.len() >= 256 {
                    return Ok(ProofBatch {
                        items,
                        next: Some(SourcePosition { block, byte: start }),
                    });
                }
                let position = SourcePosition { block, byte: a };
                let page = self.locate_if_ready(self.printed_position(position, false)?)?;
                items.push(ProofItem {
                    hit,
                    kind,
                    suggestion,
                    page,
                });
            }
        }
        Ok(ProofBatch { items, next: None })
    }
}
