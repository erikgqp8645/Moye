"""ABI v1 and layout invariants that apply to both the baseline and v2."""

import unittest

from moye_abi import Bridge, BridgeError


class LayoutCase(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.bridge = Bridge()

    def check_error(self, code, function, *args, **kwargs):
        with self.assertRaises(BridgeError) as caught:
            function(*args, **kwargs)
        self.assertEqual(caught.exception.code, code, str(caught.exception))

    def checked_pages(self, session, blocks, columns=11):
        # Compare every range to the next bytes of the input, including hidden marks.
        source = [b["text"].encode("utf-8") for b in blocks]
        block = offset = index = 0
        while block < len(source):
            response = self.bridge.request("page", session=session, index=index)
            page = response["page"]
            self.assertIsNotNone(page, (index, block, offset))
            progress = response["progress"]
            self.assertGreater(progress["ready_pages"], index)
            self.assertIn(progress["total_pages"], (None, progress["ready_pages"]))
            self.assertEqual((page["index"], page["width"], page["height"]), (index, 550, 778))
            self.assertTrue(page["glyphs"], f"empty page {index}")
            column = 0
            for glyph in page["glyphs"]:
                data = glyph["text"].encode("utf-8")
                self.assertTrue(data)
                self.assertLess(block, len(source))
                end = offset + len(data)
                self.assertEqual(glyph["source"], {"block": block, "start": offset, "end": end})
                self.assertEqual(data, source[block][offset:end])
                if end == len(source[block]):
                    block, offset = block + 1, 0
                else:
                    offset = end

                self.assertTrue(column <= glyph["column"] < columns, glyph)
                column = glyph["column"]
                self.assertTrue(0 < glyph["x"] < page["width"], glyph)
                self.assertGreaterEqual(glyph["y"], 65)
                self.assertGreaterEqual(glyph["advance"], 0)
                self.assertLessEqual(glyph["y"] + glyph["advance"], 713.01, glyph)
                self.assertGreater(glyph["font_size"], 0)
                self.assertIn(glyph["lane"], ("main", "gloss_right", "gloss_left"))
                self.assertIn(glyph["kind"], ("paragraph", "heading", "verse", "lyric", "note"))
                for flag in ("hidden", "vermilion", "wave"):
                    self.assertIs(type(glyph[flag]), bool)
            anchors = [page["glyphs"][0], page["glyphs"][-1]]
            hidden = next((g for g in page["glyphs"] if g["hidden"]), None)
            if hidden is not None:
                anchors.append(hidden)
            for glyph in anchors:
                pos = glyph["source"]
                located = self.bridge.request("locate", session=session,
                                              source={"block": pos["block"], "byte": pos["start"]})
                self.assertEqual(located["index"], index)
            yield page
            index += 1
        eof = self.bridge.request("page", session=session, index=index)
        self.assertIsNone(eof["page"])
        self.assertEqual(eof["progress"], {"ready_pages": index, "total_pages": index})

    def render(self, text, kind="paragraph", **options):
        blocks = [{"text": text, "kind": kind}]
        with self.bridge.session(document={"blocks": blocks}, options=options) as opened:
            return list(self.checked_pages(opened["session"], blocks, options.get("columns", 11)))


class AbiTests(LayoutCase):
    def test_independent_frame_rules_and_facing_fish(self):
        blocks = [{"text": "春風【小字】吹來。"}]
        for frame, rules in ((True, True), (True, False), (False, True), (False, False)):
            design = dict(no_frame=not frame, no_rules=not rules, rule_ink="red", strength=50,
                          rule_width=30, thin_mouth=True, sizes=dict(gloss_face="ming"))
            options = dict(columns=6, single_frame=True, black_mouth=True, design=design)
            with self.bridge.session(document={"blocks": blocks}, options=options) as book:
                page = self.bridge.request("book_page", session=book["session"], part="body", index=0)
                lines = page["frame"]["rules"]
                fish = page["frame"]["fish"]
                self.assertEqual(len(fish), 2 if frame and rules else 0)
                self.assertEqual(sum(line[2] == 1 for line in lines), 4 if frame else 0)
                self.assertEqual(sum(line[2] == 4 for line in lines), 2 if frame and rules else 0)
                self.assertEqual(sum(line[2] == 0.3 for line in lines), (5 + frame) if rules else 0)
                self.assertTrue(page["decorations"])
                if fish:
                    self.assertLess(fish[0][0][1], fish[0][3][1])
                    self.assertGreater(fish[1][0][1], fish[1][3][1])
        self.check_error("invalid_options", self.bridge.request, "open", document={"blocks": blocks},
                         options={"design": {"strength": 101}})

    def test_number_display_keeps_original_byte_ranges_and_searchable_corrections(self):
        text = '“第12卷”乾隆25年，2026年。3.14 v1.2.3 [12]'
        options = dict(digits='han', quote_style='corner', volume_digits='horizontal')
        glyphs = self.render(text, **options)[0]['glyphs']
        self.assertEqual(''.join(g.get('display', g['text']) for g in glyphs),
                         '「第12卷」乾隆二十五年，二〇二六年。3.14 v1.2.3 [12]')
        self.assertEqual([g['text'] for g in glyphs if g.get('figure') == 'horizontal'], ['1', '2'])
        with self.bridge.session(document={'blocks': [{'text': text}]}, options=options) as opened:
            session = opened['session']
            call = self.bridge.request
            start = text.encode().index(b'25')
            hit = call('find_text', session=session, query='25')['hit']
            self.assertEqual(hit['range'], dict(block=0, start=start, end=start + 2))
            call('replace', session=session, range=hit['range'], expected='25', text='26')
            result = call('page', session=session, index=0)['page']['glyphs']
            self.assertIn('二十六年', ''.join(g.get('display', g['text']) for g in result))
            call('undo', session=session)
            self.assertEqual(call('page', session=session, index=0)['page']['glyphs'], glyphs)

    def test_frameless_preserves_pages_notes_and_contents_destinations(self):
        blocks = [{"kind": "heading", "level": 1, "text": "春日"},
                  {"text": "桃花[1]映水。"}, {"text": "[1]舊注。"}, {"text": "江南" * 180}]
        options = dict(half_rail=True, black_mouth=True, side_double=True, columns=5)
        with self.bridge.session(document={"blocks": blocks}, options=options) as opened:
            session = opened["session"]

            def pages():
                return [self.bridge.request("book_page", session=session, part=part, index=i, book={})
                        for part, i in (("cover", 0), ("contents", 0), ("body", 0), ("body", 1))]

            before = pages()
            self.assertTrue(before[2]["note_links"])
            progress = self.bridge.request("progress", session=session)
            result = self.bridge.request("configure", session=session, options=dict(options, frameless=True))
            self.assertEqual(result["progress"], progress["progress"])
            after = pages()
            self.assertEqual(before[0], after[0])
            for old, new in zip(before[1:], after[1:]):
                for key in ("page", "decorations", "note_links", "verso"):
                    self.assertEqual(old[key], new[key])
                self.assertEqual(new["links"][:-2], old["links"][:-2])
                for a, b in zip(old["links"][-2:], new["links"][-2:]):
                    self.assertEqual((a["part"], a["index"]), (b["part"], b["index"]))
                    self.assertGreaterEqual(b["y"], 180)
                    self.assertLessEqual(b["y"] + b["height"], 598)
            self.bridge.request("configure", session=session, options=options)
            self.assertEqual([p["links"] for p in pages()], [p["links"] for p in before])

    def test_annotation_list_pages_hidden_entries_and_retains_source_bytes(self):
        with self.bridge.session(document={"blocks": [{"text": "山清，水秀。"}]}) as opened:
            session = opened["session"]
            for word, start in [("秀", 12), ("山", 0)]:
                self.bridge.request("annotate", session=session, expected=word, remove=False,
                                    annotation={"kind": "circle", "ink": "black",
                                                "range": {"block": 0, "start": start, "end": start + 3}})
            self.bridge.request("show_annotations", session=session, visible=False)
            page = self.bridge.request("annotation_list", session=session, offset=1, limit=1)
            self.assertEqual(page, {"total": 2, "items": [{
                "range": {"block": 0, "start": 12, "end": 15}, "kind": "circle", "ink": "black",
                "before": "山清，水", "selected": "秀", "after": "。"}]})
            self.assertEqual(self.bridge.request("annotation_list", session=session, offset=2, limit=64),
                             {"total": 2, "items": []})
            for offset, limit in ((3, 1), (0, 0), (0, 65)):
                self.check_error("invalid_request", self.bridge.request, "annotation_list",
                                 session=session, offset=offset, limit=limit)

    def test_flow_ink_is_not_editable_body_text_even_on_a_standalone_comment_page(self):
        blocks = [{"text": "舟入柳陰。篙聲【舊注】"}, {"text": "次段"}]
        with self.bridge.session(document={"blocks": blocks}, options={"columns": 1}) as opened:
            session = opened["session"]
            call = self.bridge.request
            def page(i):
                return call("book_page", session=session, part="body", book={}, index=i, proof=True)

            original = page(0)["page"]
            anchor = {"block": 0, "start": 3, "end": 6}
            for kind, text in (("side", "有神"), ("inline", "輕舟"), ("paragraph", "一轉")):
                call("annotate", session=session, expected="入", remove=False,
                     annotation={"kind": kind, "range": anchor, "ink": "black", "text": text})
            first = page(0)
            self.assertNotIn("flow_ink", first["page"])
            self.assertEqual("".join(g["text"] for g in first["page"]["glyphs"]), blocks[0]["text"])
            self.assertEqual(len(first["annotations"]["glyphs"]), 4)
            comment = page(1)
            self.assertEqual(comment["page"]["glyphs"], [])
            self.assertEqual(comment["reserved_source"], {"block": 0, "byte": 3})
            self.assertEqual("".join(g["text"] for g in comment["annotations"]["glyphs"]), "一轉")
            next_block = {"block": 1, "byte": 0}
            self.assertEqual(call("locate", session=session, source=next_block)["index"], 2)
            call("show_annotations", session=session, visible=False)
            self.assertEqual(call("locate", session=session, source=next_block)["index"], 1)
            self.assertEqual(page(0)["page"], original)
            self.assertNotIn("annotations", page(0))

    def test_proofread_uses_current_manuscript_without_advancing_the_page_frontier(self):
        blocks = [{"text": "山" * 180000}, {"text": "乾隆2S年。"}]
        with self.bridge.session(document={"blocks": blocks}) as opened:
            session = opened["session"]
            first = self.bridge.request("proofread", session=session)
            self.assertEqual(first, {"items": [], "next": {"block": 1, "byte": 0}})
            result = self.bridge.request("proofread", session=session, **{"from": first["next"]})
            span = {"block": 1, "start": 7, "end": 8}
            self.assertEqual(result, {"items": [{
                "range": span, "before": "乾隆2", "text": "S", "after": "年。", "protected": False,
                "kind": "number", "suggestion": "5", "page": None,
            }], "next": None})
            self.assertEqual(self.bridge.request("progress", session=session)["progress"], opened["progress"])
            self.bridge.request("replace", session=session, range=span, expected="S", text="5")
            self.assertEqual(self.bridge.request("proofread", session=session, **{"from": first["next"]}),
                             {"items": [], "next": None})

    def test_find_text_returns_one_original_range_without_paginating(self):
        blocks = [{"text": "山" * 4000}, {"text": "甲髙峯，东风。乙"}]
        with self.bridge.session(document={"blocks": blocks}, options={"traditional": True}) as opened:
            args = dict(session=opened["session"], query="高峰，東風")
            self.assertEqual(self.bridge.request("find_text", **args), {"hit": None})
            args.update(scripts=True, variants=True)
            result = self.bridge.request("find_text", **args)
            self.assertEqual(result, {"hit": {"range": {"block": 1, "start": 3, "end": 18},
                                             "before": "甲", "text": "髙峯，东风",
                                             "after": "。乙", "protected": False}})
            cursor = {"from": {"block": 1, "byte": 18}}
            self.assertEqual(self.bridge.request("find_text", **args, **cursor), {"hit": None})
            self.assertEqual(self.bridge.request("find_text", backwards=True, **args, **cursor), result)
            self.check_error("invalid_source", self.bridge.request, "find_text", **args,
                             **{"from": {"block": 1, "byte": 4}})
            self.check_error("invalid_query", self.bridge.request, "find_text",
                             session=opened["session"], query="甲\n乙")
            self.assertEqual(self.bridge.request("progress", session=opened["session"])["progress"],
                             opened["progress"])

    def test_right_to_left_grid_and_alternating_rail(self):
        blocks = [{"text": "山川水月"} for _ in range(23)]
        for half, centers in [(False, [503] * 3), (True, [453.25, 506.75, 453.25])]:
            with self.subTest(half_rail=half), self.bridge.session(
                document={"blocks": blocks}, options={"half_rail": half}
            ) as opened:
                self.assertEqual(opened["outline"], [])
                pages = list(self.checked_pages(opened["session"], blocks))
                self.assertEqual([len(p["glyphs"]) for p in pages], [44, 44, 4])
                for page, right in zip(pages, centers):
                    for i, glyph in enumerate(page["glyphs"]):
                        column, row = divmod(i, 4)
                        self.assertEqual(glyph["column"], column)
                        self.assertEqual(glyph["lane"], "main")
                        self.assertAlmostEqual(glyph["x"], right - 41 * column, delta=0.01)
                        self.assertAlmostEqual(glyph["y"], 65 + row * 30.5325, delta=0.01)
                        self.assertAlmostEqual(glyph["advance"], 30.5325, delta=0.001)
                        self.assertAlmostEqual(glyph["font_size"], 29.5)

    def test_graphemes_and_utf8_positions(self):
        clusters = ["甲", "𠀀", "e\u0301", "木\U000e0100", "👩‍💻", "乙"] * 7
        text = "".join(clusters)
        blocks = [{"text": text}]
        with self.bridge.session(document={"blocks": blocks}, options={"columns": 1}) as opened:
            session = opened["session"]
            actual = [g["text"] for p in self.checked_pages(session, blocks, 1) for g in p["glyphs"]]
            self.assertEqual(actual, clusters)
            byte = len("甲𠀀e".encode())
            result = self.bridge.request("locate", session=session, source={"block": 0, "byte": byte})
            self.assertEqual(result["index"], 0)  # a scalar boundary inside e + combining accent
            for b, offset in [(0, 1), (0, 4), (0, len(text.encode())), (1, 0)]:
                self.check_error("invalid_source", self.bridge.request, "locate", session=session,
                                 source={"block": b, "byte": offset})

    def test_explicit_blocks_and_outline_destinations(self):
        blocks = [
            {"kind": "heading", "level": 1, "text": "卷一"},
            {"kind": "verse", "text": "春雨過江南，花香入客衫。"},
            {"kind": "heading", "level": 2, "text": "秋夜"},
            {"kind": "lyric", "text": "月色清如水，庭前桂影疏。"},
            {"kind": "note", "text": "一作庭間。"},
        ]
        for smart in (False, True):
            with self.subTest(smart=smart), self.bridge.session(
                document={"blocks": blocks}, options={"columns": 1, "smart": smart}
            ) as opened:
                self.assertEqual(opened["outline"], [
                    {"block": 0, "level": 1, "title": "卷一"},
                    {"block": 2, "level": 2, "title": "秋夜"},
                ])
                session = opened["session"]
                destination = self.bridge.request("locate", session=session, source={"block": 2, "byte": 0})
                self.assertGreater(destination["index"], 0)
                pages = list(self.checked_pages(session, blocks, 1))
                self.assertEqual(pages[destination["index"]]["glyphs"][0]["source"]["block"], 2)
                for page in pages:
                    for glyph in page["glyphs"]:
                        self.assertEqual(glyph["kind"], blocks[glyph["source"]["block"]]["kind"])

    def test_lazy_navigation_and_reconfiguration(self):
        doc = {"blocks": [{"text": "東風𠀀山川" * 120}]}
        initial = {"ready_pages": 0, "total_pages": None}
        options = {"columns": 1, "font_size": 36, "half_rail": True}
        with self.bridge.session(document=doc, options=options) as opened:
            self.assertEqual(opened["progress"], initial)
            session = opened["session"]
            call = self.bridge.request
            self.assertEqual(call("progress", session=session)["progress"], initial)
            result = call("page", session=session, index=3)
            self.assertEqual(result["progress"], {"ready_pages": 4, "total_pages": None})
            self.assertEqual(call("page", session=session, index=0)["progress"], result["progress"])
            anchor = result["page"]["glyphs"][0]["source"]
            source = {"block": anchor["block"], "byte": anchor["start"]}
            self.assertEqual(call("locate", session=session, source=source)["index"], 3)

            self.check_error("invalid_options", call, "configure", session=session,
                             options={"columns": 16, "font_size": 29.5})
            self.assertEqual(call("progress", session=session)["progress"], result["progress"])
            self.assertEqual(call("page", session=session, index=3), result)
            self.assertEqual(call("configure", session=session, options={})["progress"], initial)
            new = call("locate", session=session, source=source)
            self.assertEqual(new["index"], 0)
            page = call("page", session=session, index=new["index"])["page"]
            self.assertIn(anchor, [g["source"] for g in page["glyphs"]])
            with self.bridge.session(document=doc) as fresh:
                self.assertNotEqual(fresh["session"], session)
                self.assertEqual(call("page", session=fresh["session"], index=0)["page"], page)
            end = call("page", session=session, index=9999)
            self.assertIsNone(end["page"])
            self.assertEqual(end["progress"]["total_pages"], end["progress"]["ready_pages"])
            self.assertEqual(call("page", session=session, index=0)["page"], page)

    def test_vermilion_keeps_decimal_time_and_latin_punctuation(self):
        text = "甲，3.14、12:30及A,B。"
        for style, red in [("original", ""), ("vermilion", "，、。")]:
            glyphs = self.render(text, punctuation=style)[0]["glyphs"]
            self.assertEqual("".join(g["text"] for g in glyphs if g["vermilion"]), red)
            self.assertFalse(any(g["hidden"] for g in glyphs))

    def test_unavoidable_breaks_still_consume_source(self):
        pages = self.render("山" + "，》" * 120 + "水", columns=1, font_size=36)
        self.assertGreater(len(pages), 1)

    def test_borrowed_length_errors_and_closed_handle(self):
        raw = self.bridge.raw
        for data in (None, b"", b"\xff", b"{", b'{"op":"invalid"}', b'{"op":"page","session":1,"index":-1}'):
            self.check_error("invalid_request", raw, data)
        data = '{"op":"open","document":{"blocks":[{"text":"甲\\u0000𠀀"}]}}'.encode()
        self.check_error("invalid_request", raw, data + b"\0")
        opened = raw(data + b"not part of request", len(data))
        session = opened["session"]
        try:
            page = self.bridge.request("page", session=session, index=0)["page"]
            self.assertEqual("".join(g["text"] for g in page["glyphs"]), "甲\0𠀀")
        finally:
            self.assertEqual(self.bridge.request("close", session=session), {})
        for op in ("progress", "close"):
            self.check_error("unknown_session", self.bridge.request, op, session=session)
        self.check_error("unknown_session", self.bridge.request, "page", session=session, index=0)

    def test_reject_invalid_documents_and_options(self):
        for blocks in ([], [{"text": "　 "}], [{"text": "甲\n乙"}], [{"text": "甲\r乙"}],
                       [{"text": "甲", "level": 1}], [{"text": "甲", "kind": "heading"}],
                       [{"text": "甲", "kind": "heading", "level": 7}]):
            self.check_error("invalid_document", self.bridge.request, "open", document={"blocks": blocks})
        doc = {"blocks": [{"text": "甲"}]}
        for options in ({"columns": 0}, {"columns": 17}, {"font_size": 11.9},
                        {"font_size": 36.1}, {"columns": 13, "font_size": 35}):
            self.check_error("invalid_options", self.bridge.request, "open", document=doc, options=options)
        self.check_error("invalid_request", self.bridge.request, "open", document=doc,
                         options={"fontSize": 29.5})
        self.render("甲乙", columns=16, font_size=28.1875)  # exactly 451 pt


if __name__ == "__main__":
    unittest.main()
