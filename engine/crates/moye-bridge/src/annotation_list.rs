use super::{Annotation, Error, LayoutSession, ResultData, Serialize, SourceRange};

#[derive(Serialize)]
pub(super) struct Entry {
    #[serde(flatten)]
    annotation: Annotation,
    before: String,
    selected: String,
    after: String,
}

// Even a single grapheme can contain arbitrarily many combining marks.
fn excerpt(text: &str, limit: usize) -> String {
    match text.char_indices().nth(limit) {
        Some((end, _)) => format!("{}…", &text[..end]),
        None => text.to_owned(),
    }
}

pub(super) fn read(
    layout: &LayoutSession,
    offset: usize,
    limit: usize,
) -> Result<ResultData, Error> {
    let annotations = layout.annotations();
    if offset > annotations.len() || !(1..=64).contains(&limit) {
        return Err(Error {
            code: "invalid_request",
            message: "评点起点超出范围或每次读取的条数不在 1–64 之间。".into(),
        });
    }
    let blocks = &layout.source_document().blocks;
    let items = annotations[offset..]
        .iter()
        .take(limit)
        .map(|item| {
            let SourceRange { block, start, end } = item.range;
            let text = &blocks[block].text;
            let before = match text[..start].char_indices().rev().nth(16) {
                Some((i, c)) => format!("…{}", &text[i + c.len_utf8()..start]),
                None => text[..start].to_owned(),
            };
            Entry {
                annotation: Annotation {
                    text: excerpt(&item.text, 1024),
                    ..*item
                },
                before,
                selected: excerpt(&text[start..end], 128),
                after: excerpt(&text[end..], 16),
            }
        })
        .collect();
    Ok(ResultData::AnnotationList {
        total: annotations.len(),
        items,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use moye_model::{AnnotationKind, Block, Document, Ink, LayoutOptions};

    #[test]
    fn reads_bounded_originals_even_for_hidden_and_unlaid_blocks() {
        let prefix = "𠮷".repeat(5000);
        let selected = "㓆風".repeat(100);
        let mut layout = LayoutSession::new_with_copyright_ranges(
            Document {
                blocks: vec![
                    Block::paragraph("版權"),
                    Block::paragraph(format!("{prefix}{selected}{}", "雨".repeat(5000))),
                ],
                ..Default::default()
            },
            LayoutOptions {
                omit_copyright: true,
                traditional: true,
                ..Default::default()
            },
            false,
            std::iter::once(0..1).collect(),
        )
        .unwrap();
        let annotation = |block, start, end| Annotation {
            range: SourceRange { block, start, end },
            kind: AnnotationKind::Dot,
            ink: Ink::Black,
            text: String::new(),
        };
        let far = annotation(1, prefix.len(), prefix.len() + selected.len());
        layout
            .load_annotations(vec![far.clone(), annotation(0, 0, 3)])
            .unwrap();
        layout.show_annotations(false);
        let progress = layout.progress();
        let batch = |offset| {
            let ResultData::AnnotationList { total, items } = read(&layout, offset, 1).unwrap()
            else {
                panic!("expected annotation list")
            };
            assert_eq!(total, 2);
            items
        };
        let first = batch(0);
        assert_eq!(first.len(), 1);
        assert_eq!(first[0].selected, "版");
        let entry = &batch(1)[0];
        assert_eq!(entry.annotation, far);
        assert_eq!(entry.before, format!("…{}", "𠮷".repeat(16)));
        assert_eq!(entry.selected, format!("{}…", "㓆風".repeat(64)));
        assert_eq!(entry.after, format!("{}…", "雨".repeat(16)));
        assert!(batch(2).is_empty());
        for (offset, limit) in [(0, 0), (0, 65), (usize::MAX, 1)] {
            assert!(matches!(
                read(&layout, offset, limit),
                Err(Error {
                    code: "invalid_request",
                    ..
                })
            ));
        }
        assert_eq!(layout.progress(), progress);
        assert!(!layout.annotations_visible());
        assert!(!layout.can_undo());
    }
}
