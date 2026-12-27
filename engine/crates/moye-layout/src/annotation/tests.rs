use super::*;
use moye_model::{Document, Ink, Lane, LayoutOptions, Punctuation};
use AnnotationKind::*;

fn item(block: usize, start: usize, end: usize, kind: AnnotationKind, text: &str) -> Annotation {
    Annotation {
        range: SourceRange { block, start, end },
        kind,
        ink: Ink::Vermilion,
        text: text.into(),
    }
}

fn layout(blocks: Vec<Block>) -> LayoutSession {
    LayoutSession::new(
        Document {
            blocks,
            ..Default::default()
        },
        LayoutOptions::default(),
    )
    .unwrap()
}

#[test]
fn side_ink_shares_a_marked_anchor_without_moving_or_overprinting_text() {
    let mut book = layout(vec![Block::paragraph("舟入柳陰。")]);
    let before = book.page(0).unwrap();
    book.annotate(item(0, 3, 6, Circle, ""), "入", false)
        .unwrap();
    let mut side = item(0, 3, 6, Side, "有神");
    side.ink = Ink::Black;
    book.annotate(side.clone(), "入", false).unwrap();
    assert_eq!(book.page(0).unwrap(), before);
    let layer = book.annotation_layer(&before);
    assert_eq!(layer.marks.len(), 1);
    assert_eq!(layer.glyphs.len(), 2);
    let anchor = &before.glyphs[1];
    for g in &layer.glyphs {
        assert!(!g.vermilion && g.source == side.range);
        assert!(g.y >= anchor.y && g.y + g.font_size <= anchor.y + anchor.advance);
        assert!((g.x - anchor.x).abs() >= (anchor.font_size + g.font_size) / 2.);
        assert!((g.x - layer.marks[0].x).abs() > layer.marks[0].rx + g.font_size / 2.);
    }
    assert_eq!(
        book.annotate(item(0, 3, 6, Side, "一二三四五"), "入", false),
        Err(LayoutError::InvalidAnnotation)
    );
    book.annotate(side, "入", true).unwrap();
    assert!(book.annotation_layer(&before).glyphs.is_empty());
    book.undo().unwrap();
    assert_eq!(book.annotation_layer(&before).glyphs.len(), 2);
}

#[test]
fn inline_pairs_reflow_with_the_last_selected_grapheme_and_leave_real_glosses_searchable() {
    let text = "一二三四五六七八九十甲乙【舊注】丙。";
    let mut book = layout(vec![Block::paragraph(text)]);
    book.reconfigure(LayoutOptions {
        columns: 1,
        grid_rows: 10,
        ..Default::default()
    })
    .unwrap();
    let original = book.pages().collect::<Vec<_>>();
    let note = item(0, 24, 30, Inline, "一入字寫盡舟行之輕");
    book.annotate(note.clone(), "九十", false).unwrap();
    assert_eq!(
        book.locate_source(SourcePosition { block: 0, byte: 27 })
            .unwrap(),
        1
    );
    let pages = book.pages().collect::<Vec<_>>();
    assert!(pages[0].flow_ink.is_empty());
    let page = &pages[1];
    let ink = book.annotation_layer(page).glyphs;
    assert_eq!(
        ink.iter().map(|g| g.text.as_str()).collect::<String>(),
        note.text
    );
    assert!(ink[..5]
        .iter()
        .all(|g| g.x > page.glyphs[0].x && g.lane == Lane::GlossRight));
    assert!(ink[5..]
        .iter()
        .all(|g| g.x < page.glyphs[0].x && g.lane == Lane::GlossLeft));
    assert_eq!(ink[0].y, ink[5].y);
    assert_eq!(page.glyphs[0].text, "十");
    assert_eq!(page.glyphs[1].text, "甲");
    assert!(ink
        .iter()
        .all(|g| g.y >= page.glyphs[0].y + page.glyphs[0].advance
            && g.y + g.font_size <= page.glyphs[1].y));
    assert_eq!(
        pages
            .iter()
            .flat_map(|p| &p.glyphs)
            .map(|g| g.text.as_str())
            .collect::<String>(),
        text
    );
    assert!(book
        .find_text("舟行", None, false, false, false)
        .unwrap()
        .is_none());
    assert!(book
        .find_text("十甲乙【舊注】", None, false, false, false)
        .unwrap()
        .is_some());
    book.show_annotations(false);
    assert_eq!(book.pages().collect::<Vec<_>>(), original);
    book.show_annotations(true);
    assert_eq!(book.pages().collect::<Vec<_>>(), pages);
    book.undo().unwrap();
    assert_eq!(book.pages().collect::<Vec<_>>(), original);
}

#[test]
fn paragraph_column_has_its_own_page_boundary_but_no_editable_bytes() {
    let mut book = layout(vec![Block::paragraph("前段"), Block::paragraph("次段")]);
    book.reconfigure(LayoutOptions {
        columns: 1,
        grid_rows: 20,
        ..Default::default()
    })
    .unwrap();
    let note = item(0, 0, 3, Paragraph, "篇中轉折。");
    book.annotate(note.clone(), "前", false).unwrap();
    let other = item(0, 3, 6, Paragraph, "改批");
    assert_eq!(
        book.annotations_at(other.range, "段").unwrap().as_slice(),
        std::slice::from_ref(&note)
    );
    book.annotate(other.clone(), "段", false).unwrap();
    assert_eq!(book.annotations()[0].range, note.range);
    assert_eq!(
        book.locate_source(SourcePosition { block: 1, byte: 0 })
            .unwrap(),
        2
    );
    let page = book.page(1).unwrap();
    assert!(page.glyphs.is_empty());
    let ink = book.annotation_layer(&page).glyphs;
    assert_eq!(ink[0].text, "改");
    assert_eq!(ink[0].y, 65.0 + 2.0 * book.grid_pitch().unwrap());
    assert_eq!(book.remove(1, None), Err(LayoutError::EmptyFace));
    book.undo().unwrap();
    assert_eq!(book.page(1).unwrap().flow_ink.len(), 5);
    book.annotate(other, "段", true).unwrap();
    assert_eq!(book.page(1).unwrap().glyphs[0].text, "次");
    book.undo().unwrap();
    book.remove(0, None).unwrap();
    assert!(book.annotations().is_empty());
    book.undo().unwrap();
    assert_eq!(book.annotations(), &[note]);
    assert_eq!(book.page(2).unwrap().glyphs[0].text, "次");
}

#[test]
fn summary_follows_the_last_paragraph_comment_across_a_page_break() {
    let mut book = layout(vec![Block::paragraph("舟行。")]);
    book.reconfigure(LayoutOptions {
        columns: 1,
        ..Default::default()
    })
    .unwrap();
    book.annotate(item(0, 0, 3, Paragraph, "此段"), "舟", false)
        .unwrap();
    book.annotate(item(0, 3, 6, Summary, "全篇"), "行", false)
        .unwrap();
    let first = book.page(0).unwrap();
    assert!(book.annotation_layer(&first).is_empty());
    let last = book.page(1).unwrap();
    let notes = book.annotation_layer(&last).glyphs;
    assert_eq!(
        notes.iter().map(|g| g.text.as_str()).collect::<String>(),
        "此段全篇"
    );
    assert!(notes[2].y > 713.);
}

#[test]
fn changed_byte_width_hidden_stops_and_new_page_parameters_keep_ink_on_the_manuscript() {
    let mut book = layout(vec![
        Block::paragraph("㓆舟，入。柳陰。"),
        Block::paragraph("新段"),
    ]);
    book.annotate(item(0, 3, 12, Inline, "輕舟"), "舟，入", false)
        .unwrap();
    book.annotate(item(0, 3, 12, Paragraph, "極輕"), "舟，入", false)
        .unwrap();
    book.replace(item(0, 0, 3, Dot, "").range, "㓆", "𠗣夜")
        .unwrap();
    for punctuation in [
        Punctuation::Plain,
        Punctuation::Vermilion,
        Punctuation::Original,
    ] {
        book.reconfigure(LayoutOptions {
            punctuation,
            traditional: true,
            ..Default::default()
        })
        .unwrap();
        let page = book.page(0).unwrap();
        let ink = book.annotation_layer(&page).glyphs;
        assert!(ink
            .iter()
            .all(|g| g.source.start == 7 && g.source.end == 16));
        assert_eq!(page.glyphs[5].text, "。");
        assert_eq!(ink[0].y, page.glyphs[5].y + page.glyphs[5].advance);
        assert!(ink[0].y + ink[0].font_size <= page.glyphs[6].y);
        assert_eq!(ink[2].column, 1);
        assert_eq!(page.glyphs.last().unwrap().column, 2);
    }
    book.undo().unwrap();
    assert_eq!(book.page(0).unwrap().flow_ink[0].source.start, 3);
}

#[test]
fn repeated_words_move_by_original_bytes_and_share_history_with_other_ink() {
    let mut book = layout(vec![
        Block::heading(1, "聽雨"),
        Block::paragraph("㓆聽雨，聽雨。"),
    ]);
    let mark = item(1, 12, 18, Circle, "");
    let brow = item(1, 3, 18, Brow, "三番聽雨，寫盡一生");
    book.mark_name(mark.range, "聽雨", true).unwrap();
    book.annotate(mark.clone(), "聽雨", false).unwrap();
    book.annotate(brow.clone(), "聽雨，聽雨", false).unwrap();
    let before = book.annotations().to_vec();
    book.replace(item(1, 3, 9, Dot, "").range, "聽雨", "看花落")
        .unwrap();
    assert_eq!(book.annotations()[1].range.start, 15);
    book.reconfigure(LayoutOptions {
        columns: 1,
        traditional: true,
        punctuation: Punctuation::Vermilion,
        ..Default::default()
    })
    .unwrap();
    let page = book.page(1).unwrap();
    let marks = book.annotation_layer(&page).marks;
    assert_eq!(marks.len(), 2);
    assert_eq!(page.glyphs.iter().filter(|g| g.name_line).count(), 2);
    for (g, m) in page.glyphs.iter().filter(|g| g.name_line).zip(marks) {
        assert_eq!(g.y + g.advance / 2., m.y);
    }
    book.remove(0, None).unwrap();
    assert_eq!(book.annotations()[1].range.block, 0);
    book.undo().unwrap();
    book.undo().unwrap();
    assert_eq!(book.annotations(), before);
    let mut change = item(1, 12, 15, Dot, "");
    change.ink = Ink::Black;
    book.annotate(change.clone(), "聽", false).unwrap();
    assert_eq!(book.annotations()[1].range, mark.range);
    assert_eq!(book.annotations()[1].ink, Ink::Black);
    book.annotate(change, "聽", true).unwrap();
    assert_eq!(book.annotations(), &[brow]);
    book.undo().unwrap();
    book.undo().unwrap();
    assert_eq!(book.annotations(), before);
    book.restore().unwrap();
    assert!(book.annotations().is_empty());
    assert!(!book.can_undo());
}

#[test]
fn a_reflowed_selection_spans_leaves_but_prints_its_brow_only_once() {
    let mut book = layout(vec![Block::paragraph("雨".repeat(70))]);
    let mark = item(0, 30, 105, Circle, "");
    let note = item(0, 30, 105, Brow, "一段，兩葉");
    book.load_annotations(vec![note.clone(), mark.clone()])
        .unwrap();
    book.reconfigure(LayoutOptions {
        columns: 1,
        ..Default::default()
    })
    .unwrap();
    let pages = book.pages().collect::<Vec<_>>();
    let layers: Vec<_> = pages.iter().map(|p| book.annotation_layer(p)).collect();
    assert_eq!(layers.iter().map(|l| l.marks.len()).sum::<usize>(), 25);
    assert!(!layers[0].marks.is_empty() && !layers[1].marks.is_empty());
    assert_eq!(layers[0].glyphs.len(), 5);
    assert!(layers[1..].iter().all(|l| l.glyphs.is_empty()));
    book.remove(1, None).unwrap();
    assert!(book.annotations().is_empty());
    book.undo().unwrap();
    assert_eq!(book.annotations(), &[mark, note]);
    assert!(!book.can_restore());
}

#[test]
fn loading_is_atomic_and_partial_or_stale_edits_do_not_consume_history() {
    let mut book = layout(vec![Block::paragraph("山\u{e0100}聽雨")]);
    let mark = item(0, 7, 10, Dot, "");
    book.load_annotations(vec![mark.clone()]).unwrap();
    for bad in [
        item(0, 0, 3, Circle, ""),
        item(0, 7, 13, Sideline, ""),
        item(0, 7, 10, Brow, "  "),
        item(0, 7, 13, Summary, "分\n行"),
        item(1, 0, 3, Dot, ""),
    ] {
        assert!(book.load_annotations(vec![mark.clone(), bad]).is_err());
    }
    assert_eq!(
        book.annotate(mark.clone(), "雨", true),
        Err(LayoutError::StaleSelection)
    );
    assert_eq!(
        book.replace(item(0, 7, 13, Dot, "").range, "聽雨", "夜"),
        Err(LayoutError::AnnotationConflict)
    );
    assert!(!book.can_undo());
    assert_eq!(book.annotations(), &[mark]);
    assert_eq!(book.source_document().blocks[0].text, "山\u{e0100}聽雨");
    book.replace(item(0, 7, 13, Dot, "").range, "聽雨", "𠗣雨")
        .unwrap();
    assert_eq!(book.annotations()[0].range.end, 11);
    book.undo().unwrap();
    assert_eq!(book.annotations()[0].range.end, 10);
}

#[test]
fn dense_margins_stay_outside_rules_and_summaries_follow_the_work_end() {
    let mut book = layout(vec![
        Block::heading(1, "題"),
        Block::paragraph("雨".repeat(600)),
        Block::heading(1, "新篇"),
    ]);
    book.reconfigure(LayoutOptions {
        top_margin: 50,
        bottom_margin: 50,
        half_rail: true,
        ..Default::default()
    })
    .unwrap();
    let first = book.page(0).unwrap();
    let last = book
        .locate_source(SourcePosition {
            block: 1,
            byte: 1797,
        })
        .unwrap();
    let frontier = book.progress();
    for i in 0..8 {
        book.annotate(
            item(1, i * 3, i * 3 + 3, Brow, "風雨如晦，雞鳴不已"),
            "雨",
            false,
        )
        .unwrap();
    }
    book.annotate(item(0, 0, 3, Summary, &"評".repeat(64)), "題", false)
        .unwrap();
    assert_eq!(book.page(0).unwrap(), first);
    assert_eq!(book.progress(), frontier);
    let top = book.annotation_layer(&first);
    assert_eq!(top.glyphs.len(), 72);
    for (i, a) in top.glyphs.iter().enumerate() {
        assert!(a.y >= 0. && a.y + a.font_size < 34.);
        for b in &top.glyphs[..i] {
            assert!((a.x - b.x).abs() >= a.font_size || (a.y - b.y).abs() >= a.font_size);
        }
    }
    let page = book.page(last).unwrap();
    let bottom = book.annotation_layer(&page);
    assert_eq!(bottom.glyphs.len(), 64);
    assert!(bottom
        .glyphs
        .iter()
        .all(|g| g.y > 744. && g.y + g.font_size < 778. && g.x > 0. && g.x < 550.));
    book.remove(0, None).unwrap();
    assert!(book.annotations().is_empty());
    book.undo().unwrap();
    assert_eq!(book.annotations().len(), 9);
    assert_eq!(
        book.annotations_at(item(1, 99, 102, Dot, "").range, "雨")
            .unwrap()[0]
            .kind,
        Summary
    );
}
