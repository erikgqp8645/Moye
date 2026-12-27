use super::*;
use moye_model::{
    Block, Document, FlowSettings, LayoutOptions, NoteAnchor, ParagraphFlow, ReadingLayer,
};

fn book(text: &str) -> LayoutSession {
    LayoutSession::new(
        Document {
            blocks: vec![Block::paragraph(text)],
            ..Default::default()
        },
        LayoutOptions::default(),
    )
    .unwrap()
}

#[test]
fn proofread_uses_unconverted_source_and_never_measures_the_book() {
    let mut session = book("𠮷㓆春雨,推窗見南山。舟行，，雨復作。乾隆2S年。眉批云：「此處當作溪。");
    session
        .reconfigure(LayoutOptions {
            punctuation: moye_model::Punctuation::Plain,
            traditional: true,
            ..Default::default()
        })
        .unwrap();
    let batch = session.proofread(None).unwrap();
    let found: Vec<_> = batch
        .items
        .iter()
        .map(|item| {
            assert_eq!(item.page, None);
            (item.kind, item.hit.text, item.suggestion)
        })
        .collect();
    assert_eq!(
        found,
        [
            (ProofKind::Width, ",", Some('，')),
            (ProofKind::Repeated, "，，", Some('，')),
            (ProofKind::Number, "S", Some('5')),
            (ProofKind::Unpaired, "「", None),
        ]
    );
    assert_eq!(batch.items[0].hit.before, "𠮷㓆春雨");
    assert_eq!(batch.items[0].hit.range.start, 13);
    assert!(batch.next.is_none());
    assert_eq!(session.progress().ready_pages, 0);
    assert!(!session.can_undo());
    session.page(0).unwrap();
    assert_eq!(session.proofread(None).unwrap().items[0].page, Some(0));
}

#[test]
fn proofread_preserves_typographic_sequences_numbers_links_and_glosses() {
    let session = book(concat!(
        "何也？！果然！！其言……未盡——又云...。原長3.14寸，12:30至，版v1.2.3，",
        "見https://a.example/1O2?q=2S,,&x=7！[12]［2］(1)〔23〕【舊注,文，，（2S年）】",
        "見[乾隆2S年](https://x.yy/2O6)與《文》；查 https://例子.测试/甲,乙?x=2O2。",
        "「甲『乙』」“曰：‘丙’”。《卷三》It's Jane’s. ASCII, words! 2026年。"
    ));
    assert!(session.proofread(None).unwrap().items.is_empty());
    let session = book("甲）乙（丙。西元2O26年，乾隆２S年，卷１2，文,,末。");
    let batch = session.proofread(None).unwrap();
    assert_eq!(
        batch
            .items
            .iter()
            .map(|s| (s.hit.text, s.suggestion))
            .collect::<Vec<_>>(),
        [
            ("）", None),
            ("（", None),
            ("O", Some('0')),
            ("S", Some('５')),
            ("2", Some('２')),
            (",,", Some('，'))
        ]
    );
}

#[test]
fn proofread_resumes_on_a_token_boundary_in_a_dense_paragraph() {
    let session = book(&"乾隆2S年。".repeat(260));
    let batch = session.proofread(None).unwrap();
    assert_eq!(batch.items.len(), 256);
    let next = session.proofread(Some(batch.next.unwrap())).unwrap();
    assert_eq!(next.items.len(), 4);
    assert_eq!(next.items[0].hit.range.start, 256 * "乾隆2S年。".len() + 7);
    assert!(next.next.is_none());
    assert!(matches!(
        session.proofread(Some(SourcePosition { block: 0, byte: 1 })),
        Err(LayoutError::InvalidSource)
    ));
}

#[test]
fn search_expands_only_requested_direct_pairs_and_keeps_whole_graphemes() {
    let session = book("𠀀髙峯㓆神\u{e0100}e\u{301}髮明朙");
    let find = |q: &str, s, v| session.find_text(q, None, false, s, v).unwrap();
    assert!(find("高", false, false).is_none());
    assert!(find("高", true, false).is_none());
    assert!(find("高峰𠗣神", false, true).is_none());
    let hit = find("高峰𠗣神", true, true).unwrap();
    assert_eq!(
        (hit.before, hit.text, hit.after),
        ("𠀀", "髙峯㓆神\u{e0100}", "e\u{301}髮明朙")
    );
    assert_eq!((hit.range.start, hit.range.end), (4, 4 + hit.text.len()));
    assert!(find("神", false, false).is_none());
    assert!(find("e", true, true).is_none());
    assert!(find("發", true, true).is_none());
    assert!(find("鳴", true, true).is_none());
    assert_eq!(find("发", true, false).unwrap().text, "髮");
    assert_eq!(find("朙", false, true).unwrap().text, "明");
    assert_eq!(find("朙", false, false).unwrap().text, "朙");
    let pos = |byte| Some(SourcePosition { block: 0, byte });
    for byte in [1, hit.range.end - 4, usize::MAX] {
        assert!(matches!(
            session.find_text("髮", pos(byte), false, false, false),
            Err(LayoutError::InvalidSource)
        ));
    }
}

#[test]
fn search_skips_excluded_blocks_and_reports_unpaired_import_markers_without_pagination() {
    let mut session = LayoutSession::new_imported_with_notes(
        Document {
            blocks: vec![
                Block::paragraph("字甲,"),
                Block::paragraph("字乙，，"),
                Block::heading(1, "卷一"),
                Block::paragraph("字[1]字"),
            ],
            ..Default::default()
        },
        LayoutOptions {
            omit_copyright: true,
            ..Default::default()
        },
        true,
        vec![0..1],
        false,
        vec![NoteAnchor {
            source: SourceRange {
                block: 3,
                start: 3,
                end: 6,
            },
            pair: None,
            definition: false,
        }],
    )
    .unwrap();
    session
        .load_flow_settings(FlowSettings {
            paragraphs: vec![(
                1,
                ParagraphFlow {
                    layer: ReadingLayer::Gloss,
                    keep_next: false,
                },
            )],
            canon_only: true,
            ..Default::default()
        })
        .unwrap();
    let find = |text, from, backwards| {
        session
            .find_text(text, from, backwards, false, false)
            .unwrap()
    };
    assert!(find("一字", None, false).is_none());
    assert_eq!(find("卷", None, false).unwrap().range.block, 2);
    assert!(find("字[", None, false).unwrap().protected);
    let first = find("字", None, false).unwrap();
    assert!(!first.protected);
    assert_eq!((first.range.block, first.range.start), (3, 0));
    let cursor = |byte| Some(SourcePosition { block: 3, byte });
    let next = find("字", cursor(first.range.end), false).unwrap();
    assert_eq!(next.range.start, 6);
    assert_eq!(
        find("字", cursor(next.range.start), true).unwrap().range,
        first.range
    );
    assert!(find("字", cursor(next.range.end), false).is_none());
    assert!(session.proofread(None).unwrap().items.is_empty());
    assert_eq!(session.progress().ready_pages, 0);
}

#[test]
fn search_repeated_prefixes_at_the_limit_in_both_directions() {
    let query = format!("{}川", "山".repeat(127));
    let session = book(&format!("{}{}尾", "山".repeat(1024), query));
    for backwards in [false, true] {
        let found = session
            .find_text(&query, None, backwards, false, false)
            .unwrap()
            .unwrap();
        assert_eq!(found.text, query);
        assert_eq!(found.before, "山".repeat(12));
        assert_eq!(found.after, "尾");
        assert_eq!(found.range.start, 3072);
    }
    for q in [" ", "字\n句", &"字".repeat(129)] {
        assert!(matches!(
            session.find_text(q, None, false, false, false),
            Err(LayoutError::InvalidQuery)
        ));
    }
}
