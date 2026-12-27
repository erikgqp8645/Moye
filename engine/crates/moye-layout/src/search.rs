//! Search the edited manuscript without paginating or copying it to the host.
use crate::{proof::boundary, LayoutError, LayoutSession};
use moye_model::{SourcePosition, SourceRange};
use std::{collections::HashMap, sync::LazyLock};
use unicode_segmentation::UnicodeSegmentation;

mod proofread;
pub use proofread::{ProofBatch, ProofKind};

#[cfg(test)]
mod tests;

pub struct TextMatch<'a> {
    pub range: SourceRange,
    pub before: &'a str,
    pub text: &'a str,
    pub after: &'a str,
    pub protected: bool,
}

type Pairs = HashMap<char, Vec<char>>;

fn pairs(names: &[&str], extra: &[(char, char)]) -> Option<Pairs> {
    let mut pairs = Pairs::new();
    let mut add = |a, b| {
        pairs.entry(a).or_default().push(b);
        pairs.entry(b).or_default().push(a);
    };
    for name in names {
        for line in zhhz::data::dict_text(name)?.lines() {
            if line.is_empty() || line.starts_with('#') {
                continue;
            }
            let (key, values) = line.split_once('\t')?;
            let key = key.parse::<char>().ok()?;
            for value in values.split_whitespace() {
                add(key, value.parse::<char>().ok()?);
            }
        }
    }
    for &(a, b) in extra {
        add(a, b);
    }
    Some(pairs)
}

static SCRIPTS: LazyLock<Option<Pairs>> =
    LazyLock::new(|| pairs(&["STCharacters", "TSCharacters"], &[]));
static VARIANTS: LazyLock<Option<Pairs>> = LazyLock::new(|| {
    // The remaining reference pairs in glyph_audit.dart are in TWVariants.
    pairs(
        &["TWVariants", "HKVariants"],
        &[('朙', '明'), ('髙', '高'), ('册', '冊'), ('竝', '並')],
    )
});

fn key(cluster: &str, variants: bool) -> &str {
    if variants && cluster.len() >= 6 {
        let mut chars = cluster.chars();
        let base = chars.next().unwrap();
        if matches!(base, '\u{3400}'..='\u{4dbf}' | '\u{4e00}'..='\u{9fff}' | '\u{f900}'..='\u{faff}'
            | '\u{20000}'..='\u{2ee5f}' | '\u{2f800}'..='\u{2fa1f}' | '\u{30000}'..='\u{3347f}')
            && matches!(
                chars.next(),
                Some('\u{fe00}'..='\u{fe0f}' | '\u{e0100}'..='\u{e01ef}')
            )
            && chars.next().is_none()
        {
            return &cluster[..base.len_utf8()];
        }
    }
    cluster
}

// Each bit marks a query position that accepts this grapheme. Keeping all
// active prefixes avoids backtracking on repeated characters in long books.
struct Pattern {
    masks: HashMap<String, u128>,
    len: usize,
    variants: bool,
}

impl Pattern {
    fn new(
        query: &str,
        backwards: bool,
        scripts: bool,
        variants: bool,
    ) -> Result<Self, LayoutError> {
        let len = query.graphemes(true).take(129).count();
        if len > 128
            || query.trim().is_empty()
            || query.contains(['\r', '\n', '\u{2028}', '\u{2029}'])
        {
            return Err(LayoutError::InvalidQuery);
        }
        let mut masks = HashMap::new();
        for (i, cluster) in query.graphemes(true).enumerate() {
            let bit = 1u128 << if backwards { len - 1 - i } else { i };
            let cluster = key(cluster, variants);
            *masks.entry(cluster.to_owned()).or_default() |= bit;
            let Ok(c) = cluster.parse::<char>() else {
                continue;
            };
            // Direct dictionary pairs only: 发 can find 發 or 髮, but a query
            // for 發 must not find 髮 just because both simplify to 发.
            for table in [scripts.then_some(&SCRIPTS), variants.then_some(&VARIANTS)]
                .into_iter()
                .flatten()
            {
                let table = table.as_ref().ok_or(LayoutError::SourceMismatch)?;
                if let Some(others) = table.get(&c) {
                    for other in others {
                        *masks.entry(other.to_string()).or_default() |= bit;
                    }
                }
            }
        }
        Ok(Self {
            masks,
            len,
            variants,
        })
    }

    fn find(&self, text: &str, backwards: bool) -> Option<(usize, usize)> {
        let mut edges = [0; 128];
        let mut active = 0u128;
        let mut glyphs = text.grapheme_indices(true);
        let mut i = 0;
        while let Some((at, glyph)) = if backwards {
            glyphs.next_back()
        } else {
            glyphs.next()
        } {
            let end = at + glyph.len();
            edges[i] = if backwards { end } else { at };
            i = (i + 1) % self.len;
            let mask = self
                .masks
                .get(key(glyph, self.variants))
                .copied()
                .unwrap_or(0);
            active = ((active << 1) | 1) & mask;
            if active & (1 << (self.len - 1)) != 0 {
                return Some(if backwards {
                    (at, edges[i])
                } else {
                    (edges[i], end)
                });
            }
        }
        None
    }
}

impl LayoutSession {
    fn search_hidden(&self, block: usize) -> bool {
        self.flow.hidden(block)
            || self.options.omit_copyright
                && self.copyright_units.get(block).is_some_and(|&id| id != 0)
    }

    fn text_match(&self, range: SourceRange) -> TextMatch<'_> {
        let SourceRange { block, start, end } = range;
        let text = &self.source_document().blocks[block].text;
        let left = text[..start]
            .grapheme_indices(true)
            .rev()
            .nth(11)
            .map_or(0, |(i, _)| i);
        let right = text[end..]
            .grapheme_indices(true)
            .nth(12)
            .map_or(text.len(), |(i, _)| end + i);
        let i = self
            .note_anchors
            .partition_point(|n| (n.source.block, n.source.end) <= (block, start));
        TextMatch {
            range,
            before: &text[left..start],
            text: &text[start..end],
            after: &text[end..right],
            protected: self
                .note_anchors
                .get(i)
                .is_some_and(|n| n.source.block == block && n.source.start < end),
        }
    }

    /// Forward reads [from, end); backward reads [start, from). A missing
    /// cursor starts at the corresponding edge of the manuscript.
    pub fn find_text(
        &self,
        query: &str,
        from: Option<SourcePosition>,
        backwards: bool,
        scripts: bool,
        variants: bool,
    ) -> Result<Option<TextMatch<'_>>, LayoutError> {
        let pattern = Pattern::new(query, backwards, scripts, variants)?;
        let blocks = &self.source_document().blocks;
        if let Some(pos) = from {
            let text = &blocks
                .get(pos.block)
                .ok_or(LayoutError::InvalidSource)?
                .text;
            if !text.is_char_boundary(pos.byte) || !boundary(text, pos.byte) {
                return Err(LayoutError::InvalidSource);
            }
        }
        let mut indices = if backwards {
            0..from.map_or(blocks.len(), |p| p.block + 1)
        } else {
            from.map_or(0, |p| p.block)..blocks.len()
        };
        while let Some(block) = if backwards {
            indices.next_back()
        } else {
            indices.next()
        } {
            if self.search_hidden(block) {
                continue;
            }
            let text = &blocks[block].text;
            let (lo, hi) = match from.filter(|pos| pos.block == block) {
                Some(pos) if backwards => (0, pos.byte),
                Some(pos) => (pos.byte, text.len()),
                None => (0, text.len()),
            };
            let Some((a, b)) = pattern.find(&text[lo..hi], backwards) else {
                continue;
            };
            let (start, end) = (lo + a, lo + b);
            return Ok(Some(self.text_match(SourceRange { block, start, end })));
        }
        Ok(None)
    }
}
