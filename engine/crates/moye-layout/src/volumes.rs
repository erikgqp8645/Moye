use crate::{volume_heading, LayoutSession};
use moye_model::{BlockKind, Colophon, Ending, Opener, SourcePosition};
use std::collections::BTreeMap;

/// Extra faces repeat a source boundary. An inline ending belongs to an
/// ordinary body face and must not consume an additional source character.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Insert {
    Opening,
    Ending { column: u16 },
    Colophon,
    Padding,
}

impl Insert {
    pub fn separate(self) -> bool {
        !matches!(self, Self::Ending {column} if column != 0)
    }
}

#[derive(Default)]
pub(super) struct Volumes {
    starts: Vec<usize>,
    chapters: Vec<usize>,
    faces: BTreeMap<usize, (Insert, usize)>,
}

impl LayoutSession {
    pub(super) fn index_volumes(&mut self) {
        self.volumes = Volumes::default();
        if self.contents {
            return;
        }
        let d = self.options.design;
        if !d.has_inserts()
            && !d.restart
            && matches!(
                d.subtitle,
                moye_model::RailSubtitle::Auto | moye_model::RailSubtitle::Hidden
            )
        {
            return;
        }
        self.index_volume_starts();
        let volumes = &mut self.volumes;
        if d.subtitle == moye_model::RailSubtitle::Chapter {
            volumes.chapters = self
                .document
                .blocks
                .iter()
                .enumerate()
                .filter(|(_, b)| {
                    b.kind == BlockKind::Heading && !(b.level == 1 && volume_heading(&b.text))
                })
                .map(|(i, _)| i)
                .collect();
        }
        if d.opener != Opener::None && volumes.starts[0] == 0 {
            volumes.faces.insert(0, (Insert::Opening, 0));
        }
    }

    fn index_volume_starts(&mut self) {
        self.volumes.starts = self
            .document
            .blocks
            .iter()
            .enumerate()
            .filter(|(_, b)| {
                b.kind == BlockKind::Heading && b.level == 1 && volume_heading(&b.text)
            })
            .map(|(i, _)| i)
            .collect();
        if self.volumes.starts.is_empty() {
            self.volumes.starts.push(0);
        }
    }

    pub fn insert(&self, index: usize) -> Option<Insert> {
        self.volumes.faces.get(&index).map(|e| e.0)
    }

    pub fn volume_start(&self, index: usize) -> Option<usize> {
        if let Some((_, volume)) = self.volumes.faces.get(&index) {
            return Some(*volume);
        }
        let block = self.page_start(index)?.block;
        let count = self.volumes.starts.partition_point(|&start| start <= block);
        self.volumes.starts[..count].last().copied()
    }

    pub fn volume_title(&self, index: usize) -> &str {
        self.volume_start(index)
            .and_then(|i| self.document.blocks.get(i))
            .filter(|b| b.kind == BlockKind::Heading && b.level == 1 && volume_heading(&b.text))
            .map_or("", |b| b.text.trim())
    }

    pub fn chapter_title(&self, index: usize) -> &str {
        let Some(at) = self.page_start(index) else {
            return "";
        };
        let end = self.page_start(index + 1).unwrap_or(at);
        let n = self.volumes.chapters.partition_point(|&i| i <= at.block);
        let current = self.volume_start(index).unwrap_or(0);
        self.volumes.chapters[..n]
            .last()
            .filter(|&&i| i >= current)
            .or_else(|| {
                self.volumes
                    .chapters
                    .get(n)
                    .filter(|&&i| SourcePosition { block: i, byte: 0 } < end)
            })
            .map_or("", |&i| self.document.blocks[i].text.trim())
    }

    pub fn volume_first_page(&self, index: usize) -> usize {
        let Some(block) = self.volume_start(index) else {
            return 0;
        };
        let first = self.starts.partition_point(|p| p.block < block);
        (first..=index)
            .find(|i| self.volume_start(*i) == Some(block))
            .unwrap_or(first)
    }

    /// Seek only as far as the chosen volume. Metadata leaves are not text
    /// targets, so the ordinary `locate` must continue to skip them.
    pub fn volume_sample(
        &mut self,
        index: usize,
        tail: bool,
        plaque: bool,
    ) -> Result<usize, crate::LayoutError> {
        self.page(index).ok_or(crate::LayoutError::InvalidPage)?;
        if self.volumes.starts.is_empty() {
            self.index_volume_starts();
        }
        let volume = self
            .volume_start(index)
            .or_else(|| self.volumes.starts.first().copied())
            .unwrap_or(0);
        let next = self.volumes.starts.partition_point(|&i| i <= volume);
        let block = if tail {
            self.volumes
                .starts
                .get(next)
                .copied()
                .unwrap_or(self.document.blocks.len())
                - 1
        } else {
            volume
        };
        let byte = if tail {
            self.document.blocks[block]
                .text
                .char_indices()
                .next_back()
                .unwrap()
                .0
        } else {
            0
        };
        let text = self.locate(SourcePosition { block, byte })?;
        if !tail {
            return Ok(self.volume_first_page(text));
        }
        // A paragraph annotation may itself occupy the following column.
        if self.progress().ready_pages == text + 1
            && self.page_start(text + 1).is_some_and(|p| p.block == block)
        {
            self.advance(false).ok_or(crate::LayoutError::InvalidPage)?;
        }
        Ok(self
            .volumes
            .faces
            .range(text..)
            .take_while(|(_, (_, owner))| *owner == volume)
            .find_map(|(&i, &(insert, _))| {
                matches!(
                    (insert, plaque),
                    (Insert::Ending { .. }, false) | (Insert::Colophon, true)
                )
                .then_some(i)
            })
            .unwrap_or(text))
    }

    pub(super) fn finish_volume(&mut self, index: usize, end: SourcePosition, used: u16) {
        let d = self.options.design;
        if self.contents || !d.has_inserts() || used == 0 || end.byte != 0 {
            return;
        }
        let last = end.block == self.document.blocks.len();
        if !last && self.volumes.starts.binary_search(&end.block).is_err() {
            return;
        }
        let mut next = index + 1;
        if let Some(volume) = self.volume_start(index) {
            let faces = &mut self.volumes.faces;
            let sign = !d.credit.is_empty() || !d.seal.is_empty();
            if d.ending != Ending::None || sign {
                let column = used + u16::from(d.gap);
                let needed = u16::from(d.ending != Ending::None) + u16::from(sign);
                if column + needed <= self.options.columns {
                    faces.insert(index, (Insert::Ending { column }, volume));
                } else {
                    faces.insert(next, (Insert::Ending { column: 0 }, volume));
                    next += 1;
                }
            }
            if d.colophon != Colophon::None {
                if d.new_leaf && (next % 2 == 1) != self.first_verso {
                    faces.insert(next, (Insert::Padding, volume));
                    next += 1;
                }
                faces.insert(next, (Insert::Colophon, volume));
                next += 1;
            }
        }
        if !last && d.opener != Opener::None {
            self.volumes
                .faces
                .insert(next, (Insert::Opening, end.block));
        }
    }
}
