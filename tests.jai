BUILD_FLAGS :: "-output_path .build";

#import "Basic";
#import "File";
#import,file "forbear.jai";

backend: Backend;
window:  Window;
forbear: Forbear;
inter := #run create_font(read_entire_file("fonts/Inter.ttf"));
noto_sans_jp := #run create_font(read_entire_file("fonts/NotoSansJP.ttf"));
noto_sans_kr := #run create_font(read_entire_file("fonts/NotoSansKR.ttf"));
noto_sans_arabic := #run create_font(read_entire_file("fonts/NotoSansArabic.ttf"));
noto_sans_hebrew := #run create_font(read_entire_file("fonts/NotoSansHebrew.ttf"));
noto_sans_devanagari := #run create_font(read_entire_file("fonts/NotoSansDevanagari.ttf"));
noto_sans_thai := #run create_font(read_entire_file("fonts/NotoSansThai.ttf"));
noto_emoji := #run create_font(read_entire_file("fonts/NotoEmoji.ttf"));

test_start_time: float64;

#add_context suite_depth: s64;
describe :: (name: string, body: Code) #expand {
    for 1..context.suite_depth  print("    ");
    print("%:\n", name);
    context.suite_depth += 1;
    defer context.suite_depth -= 1;

    #insert body;
}
print_time :: (seconds: float64) {
    if seconds >= 1 {
        print("%s", seconds);
    } else if seconds * 1000 >= 1 {
        print("%ms", seconds * 1000);
    } else if seconds * 1000 * 1000 >= 1 {
        print("%μs", seconds * 1000 * 1000);
    } else {
        print("%ns", seconds * 1000 * 1000 * 1000);
    }
}
frame :: (body: Code) #expand {
    #insert body;
    prepare_for_next_frame();
}
test :: (name: string, body: Code) #expand {
    test_start_time = seconds_since_init();
    for 1..context.suite_depth  print("    ");
    print("% ", name);
    for 1..max(3, 100 - 4 * context.suite_depth - name.count)  print(".");

    push_frame_allocator();
    #insert body;

    memset(*window.keyboard_state.held, 0, size_of(type_of(window.mouse_state.held)));
    prepare_for_next_frame();
    // If the body of the test ran and got here, it means the asserts succeed.
    // If it had failed, the program would've exited.
    print(" \e[32mOK\e[0m (");
    print_time(seconds_since_init() - test_start_time);
    print(")\n");
}

#if OS == .WINDOWS {
    BOOL :: enum s32 { FALSE :: 0; TRUE :: 1; }
    // kernel32 :: #library,system "kernel32";
    SetConsoleOutputCP :: (wCodePageID: u32) -> BOOL #foreign kernel32;
}

main :: () {
    #if OS == .WINDOWS {
        SetConsoleOutputCP(65001);
    }

    context.assertion_failed = (loc: Source_Code_Location, message: string) -> bool {
        print(" \e[31mFAILED\e[0m\n");
        for 0..context.suite_depth  print("    ");
        print("%:%: %\n", loc.fully_pathed_filename, loc.line_number, message);
        exit(1);
        return true;
    };

    #if OS == .MACOS {
        init_backend(*backend, "forbear tests");
    } else {
        init_backend(*backend);
    }
    init_window(*backend, *window, 1280, 728, "forbear tests");

    forbear: Forbear;
    frame_arena: Frame_Arena;
    init_forbear(*forbear, *frame_arena, *backend, *window, Base_Style.{
        font = *inter,
        color = hex("#ECECEC"),
        font_size = 16,
    });

    init_font(*inter);
    init_font(*noto_sans_jp);
    init_font(*noto_sans_kr);
    init_font(*noto_sans_arabic);
    init_font(*noto_sans_hebrew);
    init_font(*noto_sans_devanagari);
    init_font(*noto_sans_thai);
    init_font(*noto_emoji);

    shallow_node_assert :: (index: s64, kind: Node.Kind, parent_index: s64) #expand {
        tree := context.forbear.node_trees[context.forbear.frame % 2];
        assert(tree[index].kind == kind, "kind=%", tree[index].kind);
        assert(tree[index].parent == parent_index, "parent=%", tree[index].parent);
    }

    test("the same component called from a macro's own body gets a different key per call", #code {
        Child :: () {
            element(Style.{width = fixed(10), height = fixed(10)});
        }
        Box :: () #expand {
            element(Style.{}, #code {
                scope(Child());
                scope(Child());
            });
        }
        scope(Box());

        tree := context.forbear.node_trees[context.forbear.frame % 2];
        assert(tree.count == 6, "count=%", tree.count);
        shallow_node_assert(0, .SCOPE, -1);
        shallow_node_assert(1, .ELEMENT, -1);
        shallow_node_assert(2, .SCOPE, 1);
        shallow_node_assert(3, .ELEMENT, 1);
        shallow_node_assert(4, .SCOPE, 1);
        shallow_node_assert(5, .ELEMENT, 1);
        assert(tree[3].key != tree[5].key, "both children have key %", tree[3].key);
    });

    wrap_arrangement :: (content:  string,
                         wrapping: Text_Wrapping,
                         width:    float,
                         x_justification := Alignment.START) -> text_index: s64 {
        parent := open_element(
            Style.{ width = fixed(width), text_wrapping = wrapping, x_justification = x_justification },
            tprint("%-%-%-%", content, wrapping, width, x_justification),
        );
        text_index := text(Style.{}, content);
        close_element(parent);
        return text_index;
    }
    Wrapped_Line :: struct {
        text:    string;
        start_x: float;
        end_x:   float;
        y:       float;
    }
    wrapped_lines :: (text_index: s64) -> [..]Wrapped_Line {
        node    := *context.forbear.node_trees[context.forbear.frame % 2][text_index];
        lines   : [..]Wrapped_Line;
        builder : String_Builder;
        for glyph: node.shaping_run.glyphs {
            position := node.glyph_positions[it_index];
            if it_index == 0 || position.y != node.glyph_positions[it_index - 1].y {
                if lines.count > 0  lines[lines.count - 1].text = builder_to_string(*builder);
                array_add(*lines, .{ start_x = position.x, y = position.y });
            }
            append(*builder, to_string(node.shaping_run.text.data + glyph.text_index, 1));
            lines[lines.count - 1].end_x = position.x + glyph.advance.x;
        }
        if lines.count > 0  lines[lines.count - 1].text = builder_to_string(*builder);
        return lines;
    }

    describe("test wrapping", #code {
        expect_lines :: (text_index: s64, expected: ..string) {
            lines := wrapped_lines(text_index);
            assert(lines.count == expected.count, "expected % lines %, got %", expected.count, expected, lines);
            for expected  assert(lines[it_index].text == it, "line %: expected \"%\", got \"%\"", it_index, it, lines[it_index].text);
        }
        close :: (a: float, b: float) -> bool { return a - b < 0.01 && b - a < 0.01; }

        //
        // ==== text wrapping tests ====
        //
        test("WORD keeps text on one line when it fits", #code {
            text_index := wrap_arrangement("a b c", .WORD, 1000);
            layout();
            expect_lines(text_index, "a b c");
        });

        test("WORD breaks after spaces when the width is too small", #code {
            text_index := wrap_arrangement("a b c", .WORD, 1);
            layout();
            expect_lines(text_index, "a ", "b ", "c");
        });

        test("WORD never breaks inside a word", #code {
            text_index := wrap_arrangement("abc def", .WORD, 1);
            layout();
            expect_lines(text_index, "abc ", "def");
        });

        test("CHARACTER breaks between any characters", #code {
            text_index := wrap_arrangement("abc", .CHARACTER, 1);
            layout();
            expect_lines(text_index, "a", "b", "c");
        });

        test("NONE never breaks on width", #code {
            text_index := wrap_arrangement("a b c", .NONE, 1);
            layout();
            expect_lines(text_index, "a b c");
        });

        test("line breaks always break, for every wrapping mode", #code {
            word      := wrap_arrangement("a\nbc", .WORD, 1000);
            character := wrap_arrangement("a\nbc", .CHARACTER, 1000);
            none      := wrap_arrangement("a\nbc", .NONE, 1000);
            layout();
            tree := context.forbear.node_trees[context.forbear.frame % 2];
            for index: int.[word, character, none] {
                expect_lines(index, "a\n", "bc");
                lines       := wrapped_lines(index);
                line_height := tree[index].shaping_run.line_height;
                assert(close(lines[1].start_x, lines[0].start_x), "% \"b\" starts at %, expected %", tree[index].style.text_wrapping, lines[1].start_x, lines[0].start_x);
                assert(close(lines[1].y - lines[0].y, line_height), "% \"b\" is % below \"a\", expected %", tree[index].style.text_wrapping, lines[1].y - lines[0].y, line_height);
            }
        });

        test("consecutive line breaks leave an empty line", #code {
            word      := wrap_arrangement("a\n\nb", .WORD, 1000);
            character := wrap_arrangement("a\n\nb", .CHARACTER, 1000);
            none      := wrap_arrangement("a\n\nb", .NONE, 1000);
            layout();
            expect_lines(word, "a\n", "\n", "b");
            expect_lines(character, "a\n", "\n", "b");
            expect_lines(none, "a\n", "\n", "b");
        });

        test("a trailing line break makes the node as tall as one more line of text", #code {
            wrappings :: Text_Wrapping.[.WORD, .CHARACTER, .NONE];
            trailing, two: [wrappings.count]s64;
            for wrappings {
                trailing[it_index] = wrap_arrangement("a\n", it, 1000);
                two[it_index]      = wrap_arrangement("a\nb", it, 1000);
            }
            layout();
            tree := context.forbear.node_trees[context.forbear.frame % 2];
            for wrappings {
                a := tree[trailing[it_index]].size.y;
                b := tree[two[it_index]].size.y;
                assert(close(a, b), "% \"a\\n\" is % tall, \"a\\nb\" is %", it, a, b);
            }
        });

        test("same text at different widths in the same frame wraps independently", #code {
            narrow := wrap_arrangement("a b c", .WORD, 1);
            wide   := wrap_arrangement("a b c", .WORD, 1000);
            layout();
            tree := context.forbear.node_trees[context.forbear.frame % 2];
            assert(tree[narrow].shaping_run.glyphs.data == tree[wide].shaping_run.glyphs.data, "expected both nodes to share the cached shaping run");
            expect_lines(narrow, "a ", "b ", "c");
            expect_lines(wide, "a b c");
        });

        test("justification aligns every wrapped line inside the node", #code {
            start  := wrap_arrangement("a bb ccc", .WORD, 1, .START);
            center := wrap_arrangement("a bb ccc", .WORD, 1, .CENTER);
            end    := wrap_arrangement("a bb ccc", .WORD, 1, .END);
            layout();
            tree := context.forbear.node_trees[context.forbear.frame % 2];
            node := tree[start];
            line_end := node.size.x / get_font_units_to_pixel(node.style.font, node.style.font_size);
            assert(wrapped_lines(start).count == 3, "expected 3 lines, got %", wrapped_lines(start));
            for line: wrapped_lines(start) {
                assert(close(line.start_x, 0), "START line \"%\" starts at %", line.text, line.start_x);
            }
            for line: wrapped_lines(center) {
                left_gap  := line.start_x;
                right_gap := line_end - line.end_x;
                assert(close(left_gap, right_gap), "CENTER line \"%\" has gaps % and %", line.text, left_gap, right_gap);
            }
            for line: wrapped_lines(end) {
                assert(close(line.end_x, line_end), "END line \"%\" ends at %, expected %", line.text, line.end_x, line_end);
            }
        });
    });

    describe("shaping cache", #code {
        CACHED :: "cached across frames";
        expected_glyphs : [..]s32;
        expected_glyphs.allocator = context.allocator;
        test("shaping text for the first time", #code {
            index := text(CACHED);
            for context.forbear.node_trees[context.forbear.frame % 2][index].shaping_run.glyphs  array_add(*expected_glyphs, it.index);
        });
        test("carrying a run over from the previous frame", #code {
            text(CACHED);
        });
        test("a run carried over twice survives new text shaped into the reused pool", #code {
            for 0..20  text("different text number % to fill the pool", it);
            index  := text(CACHED);
            glyphs := context.forbear.node_trees[context.forbear.frame % 2][index].shaping_run.glyphs;
            assert(glyphs.count == expected_glyphs.count, "expected % glyphs, got %", expected_glyphs.count, glyphs.count);
            for glyphs  assert(it.index == expected_glyphs[it_index], "glyph %: expected index %, got %", it_index, expected_glyphs[it_index], it.index);
        });
        test("line heights less than a font unit apart get their own runs", #code {
            a    := text(Style.{ line_height = line_height_percentage(1.0) }, CACHED);
            b    := text(Style.{ line_height = line_height_percentage(1.0001) }, CACHED);
            tree := context.forbear.node_trees[context.forbear.frame % 2];
            assert(tree[a].shaping_run.line_height != tree[b].shaping_run.line_height, "expected different line heights, both got %", tree[a].shaping_run.line_height);
        });
    });

    describe("word_surrounding", #code {
        test("the last word ends at the end of text that has multi-byte characters", #code {
            TEXT :: "olá mundo";
            index  := text(TEXT);
            glyphs := context.forbear.node_trees[context.forbear.frame % 2][index].shaping_run.glyphs;
            start, end := word_surrounding(TEXT, glyphs, 7);
            assert(start == 5 && end == 10, "expected 5..10, got %..%", start, end);
        });
        test("text without glyphs has an empty word", #code {
            start, end := word_surrounding("", Glyph.[], 0);
            assert(start == 0 && end == 0, "expected 0..0, got %..%", start, end);
        });
    });

    test("find_glyph_closest_to returns the closest end of a grapheme made of several glyphs", #code {
        TEXT :: "a🇧🇷b";
        index := text(TEXT);
        layout();
        node   := *context.forbear.node_trees[context.forbear.frame % 2][index];
        glyphs := node.shaping_run.glyphs;
        assert(glyphs.count == 4 && !starts_grapheme(glyphs[2]), "expected the flag to be 2 glyphs of 1 grapheme, got % glyphs", glyphs.count);

        scale      := get_font_units_to_pixel(node.style.font, node.style.font_size);
        flag_start := node.position.x + node.glyph_positions[1].x * scale;
        flag_end   := node.position.x + node.glyph_positions[3].x * scale;
        y          := node.position.y + node.size.y / 2;

        closest := find_grapheme_closest_to(node, .{flag_start + (flag_end - flag_start) * 0.4, y});
        assert(closest == 1, "0.4 of the way into the flag: expected its start at 1, got %", closest);
        closest = find_grapheme_closest_to(node, .{flag_start + (flag_end - flag_start) * 0.6, y});
        assert(closest == 9, "0.6 of the way into the flag: expected its end at 9, got %", closest);
    });

    test("the cursor at the end of text is on a new line only after a trailing line break", #code {
        Case :: struct { text: string; line: s64; at_line_start: bool; }
        cases :: Case.[.{"a\n", 1, true}, .{"a\n\n", 2, true}, .{"a\nb", 1, false}];
        indices: [cases.count]s64;
        for cases  indices[it_index] = text(it.text);
        layout();
        for cases {
            node        := *context.forbear.node_trees[context.forbear.frame % 2][indices[it_index]];
            line_height := node.shaping_run.line_height * get_font_units_to_pixel(node.style.font, node.style.font_size);
            position    := find_cursor_position(node, it.text.count, false);
            line        := cast(s64) (position.y / line_height + 0.5);
            assert(line == it.line && (position.x == 0) == it.at_line_start,
                   "\"%\": expected line %, at its start: %, got line % at x %", it.text, it.line, it.at_line_start, line, position.x);
        }
    });

    press :: (keys: ..Key) {
        using window.keyboard_state;
        for key: keys {
            events.count += 1;
            events[events.count - 1] = .{ kind = .PRESSED, key = key };
        }
    }
    describe("Input", #code {
        describe("mouse selection", #code {
            TEXT :: "hello world foo";
            double_press :: (press_byte: s64, drag_bytes: ..s64) -> selected: string, cursor: s64 {
                frame :: (event: Code) -> *Input_State #expand {
                    prepare_for_next_frame();
                    #insert event;
                    input_state := scope(use_input_state(initial_value = TEXT));
                    scope(Input(Style.{ width = fixed(500) }, input_state));
                    layout();
                    return input_state;
                }

                window.mouse_state = .{ inside = true };
                input := frame(#code {});
                input.selection = .{};

                positions: [TEXT.count]Vector2;
                for node: context.forbear.node_trees[context.forbear.frame % 2] {
                    if node.shaping_run.text != TEXT continue;
                    scale := get_font_units_to_pixel(node.style.font, node.style.font_size);
                    for node.shaping_run.glyphs {
                        positions[it.text_index] = node.position
                                                 + node.glyph_positions[it_index] * scale
                                                 + Vector2.{0, node.size.y / 2};
                    }
                }

                frame(#code { mouse_press(*window.mouse_state, .LEFT, positions[press_byte]); });
                frame(#code { mouse_release(*window.mouse_state, .LEFT); });
                frame(#code { mouse_press(*window.mouse_state, .LEFT, positions[press_byte]); });
                for drag_bytes frame(#code { window.mouse_state.position = positions[it]; });
                input = frame(#code { mouse_release(*window.mouse_state, .LEFT); });

                selected := "";
                if input.selection_anchor != -1 {
                    low := min(input.selection_anchor, input.cursor);
                    selected = to_string(  TEXT.data
                                         + low, max(input.selection_anchor, input.cursor) - low);
                }
                return selected, input.cursor;
            }

            test(
                "a double click selects the word under the pointer, with the cursor on the end closest to it",
                #code {
                    selected, cursor := double_press(7);
                    assert(   selected == "world"
                           && cursor == 6, "expected \"world\" with the cursor at 6, got \"%\" at %", selected, cursor);
                    selected, cursor = double_press(10);
                    assert(   selected == "world"
                           && cursor == 11, "expected \"world\" with the cursor at 11, got \"%\" at %", selected, cursor);
                }
            );
            test(
                "a word drag keeps the pressed word selected, on whichever half it was pressed",
                #code {
                    for press: s64.[7, 10] {
                        selected := double_press(press, 2);
                        assert(
                            selected == "hello world",
                            "pressed at %: expected \"hello world\", got \"%\"",
                            press,
                            selected
                        );
                        selected = double_press(press, 13);
                        assert(
                            selected == "world foo",
                            "pressed at %: expected \"world foo\", got \"%\"",
                            press,
                            selected
                        );
                    }
                }
            );
        });

        describe("undo and redo", #code {
            frame :: (event: Code) -> string #expand {
                prepare_for_next_frame();
                window.keyboard_state.held[0] = xx 0;
                window.keyboard_state.held[1] = xx 0;
                #insert event;
                input_state := scope(use_input_state());
                scope(Input(Style.{ width = fixed(500) }, input_state));
                layout();
                return to_string(input_state.value.data, input_state.value.count);
            }

            COMMAND :: #ifx OS == .MACOS then Key.SUPER_LEFT else Key.CONTROL_LEFT;

            test("typing, Backspace and typing again undo and redo as three steps", #code {
                FIRST :: "helo";
                SECOND :: "lo world";
                value: string;
                for FIRST frame(#code { window.text = to_string(FIRST.data + it_index, 1); });
                frame(#code { press(.BACKSPACE); });
                frame(#code { press(.BACKSPACE); });
                for SECOND value = frame(#code { window.text = to_string(  SECOND.data
                                                                         + it_index, 1); });
                assert(
                    value == "helo world",
                    "expected \"helo world\" before undoing, got \"%\"",
                    value
                );

                for string.["he", "helo", ""] {
                    value = frame(#code { window.keyboard_state.held[0] = COMMAND; press(.Z); });
                    assert(value == it, "Command+Z %: expected \"%\", got \"%\"",  it_index
                                                                                 + 1, it, value);
                }
                for string.["helo", "he", "helo world"] {
                    value = frame(#code {
                        window.keyboard_state.held[0] = COMMAND;
                        window.keyboard_state.held[1] = .SHIFT_LEFT;
                        press(.Z);
                    });
                    assert(value == it, "Command+Shift+Z %: expected \"%\", got \"%\"",  it_index
                                                                                       + 1, it, value);
                }

                frame(#code { window.text = "!"; });
                value = frame(#code { window.keyboard_state.held[0] = COMMAND; press(.Z); });
                assert(
                    value == "helo world",
                    "typing after a redo should be its own step, but Command+Z gave \"%\"",
                    value
                );
            });
            test("Backspace after moving the caret is its own step", #code {
                TYPED :: "abcd";
                value: string;
                for TYPED frame(#code { window.text = to_string(TYPED.data + it_index, 1); });
                frame(#code { press(.BACKSPACE); });
                frame(#code { press(.ARROW_LEFT); });
                value = frame(#code { press(.BACKSPACE); });
                assert(value == "ac", "expected \"ac\" before undoing, got \"%\"", value);

                for string.["abc", "abcd"] {
                    value = frame(#code { window.keyboard_state.held[0] = COMMAND; press(.Z); });
                    assert(value == it, "Command+Z %: expected \"%\", got \"%\"",  it_index
                                                                                 + 1, it, value);
                }
            });
            test("Home with the caret at the end of the text moves it to the start", #code {
                TYPED :: "abc";
                for TYPED frame(#code { window.text = to_string(TYPED.data + it_index, 1); });
                frame(#code { press(.HOME); });
                value := frame(#code { window.text = "x"; });
                assert(value == "xabc", "expected \"xabc\", got \"%\"", value);
            });
        });
    });

    hold :: (keys: ..Key) {
        using window.keyboard_state;
        for key: keys {
            // TO-DO: given we're going to change how is_key_held checks for held keys to look for
            // the code instead of looping through all held keys, we'll need to update this
            // accordingly.
            window.keyboard_state.held[it_index] = key;
        }
    }
    describe("use_selection", #code {
        Selectable_Text :: (
            selection: *Selection_State,
            content: string,
            $bindings_os: Operating_System_Tag
        ) -> bool {
            return scope(
                "Seletable_Text_Testing",
                use_selection(selection, text(content), bindings_os)
            );
        }
        describe("command + a / control + a", #code {
            run :: ($bindings_os: Operating_System_Tag) {
                test(#run tprint("%", bindings_os), #code {
                    selection := Selection_State.{ cursor = 4, selection_anchor = -1 };
                    text := "hello\nworld";
                    #if bindings_os == .MACOS {
                        hold(Key.SHIFT_LEFT, Key.COMMAND_LEFT);
                    } else {
                        hold(Key.SHIFT_LEFT, Key.CONTROL_LEFT);
                    }
                    frame(#code {
                        Selectable_Text(*selection, text, bindings_os);
                    });
                    frame(#code {
                        press(Key.A);
                        Selectable_Text(*selection, text, bindings_os);
                        assert(   selection.cursor == 4
                               && selection.selection_anchor == -1, "command+a does nothing when there's no selection active");
                    });
                    frame(#code {
                        selection.selection_anchor = 5;
                        press(Key.A);
                        Selectable_Text(*selection, text, bindings_os);
                        assert(   selection.selection_anchor == 0
                               && selection.cursor == text.count, "command+a selectes all text");
                    });
                });
            }
            // TO-DO: Find a better hierarchy for these tests.
            run(.WINDOWS);
            run(.MACOS);
            run(.LINUX);
        });
        describe("keyboard navigation by grapehemes", #code {
            grapheme_navigation_case :: (
                description: string,
                text: string,
                grapheme_indices: []s64,
            ) {
                test(description, #code {
                    selection := Selection_State.{ cursor = text.count, selection_anchor = text.count };
                    hold(Key.SHIFT_LEFT);
                    frame(#code {
                        Selectable_Text(*selection, text, OS);
                    });
                    i := grapheme_indices.count - 1;
                    while selection.cursor > 0 && i >= 0 {
                        frame(#code {
                            assert(
                                selection.cursor == grapheme_indices[i],
                                "wrongly moved to % whereas we expected %",
                                selection.cursor,
                                grapheme_indices[i]
                            );

                            press(Key.ARROW_LEFT);
                            Selectable_Text(*selection, text, OS);
                            assert(
                                selection.cursor == grapheme_indices[i - 1],
                                "wrongly moved to % whereas we expected %",
                                selection.cursor,
                                grapheme_indices[i - 1]
                            );
                        });
                        i -= 1;
                    }
                    assert(i == 0);

                    i = 0;
                    while selection.cursor < text.count && i < grapheme_indices.count {
                        frame(#code {
                            assert(
                                selection.cursor == grapheme_indices[i],
                                "wrongly moved to % whereas we expected %",
                                selection.cursor,
                                grapheme_indices[i]
                            );

                            press(Key.ARROW_RIGHT);
                            Selectable_Text(*selection, text, OS);
                            assert(
                                selection.cursor == grapheme_indices[i + 1],
                                "wrongly moved to % whereas we expected %",
                                selection.cursor,
                                grapheme_indices[i + 1]
                            );
                        });
                        i += 1;
                    }
                    assert(i == grapheme_indices.count - 1);
                });
            }

            grapheme_navigation_case("Latin, precomposed é", "héllo", s64.[0, 1, 3, 4, 5, 6]);
            grapheme_navigation_case(
                "Latin, e + combining acute",
                "he\u0301llo",
                s64.[0, 1, 4, 5, 6, 7],
            );
            grapheme_navigation_case("Latin, stacked combining marks", "ạ́b", s64.[0, 5, 6]);
            grapheme_navigation_case("CRLF is one grapheme", "a\r\nb", s64.[0, 1, 3, 4]);
            context.forbear.base_style.font = *noto_sans_jp;
            context.forbear.base_style.language = .CHINESE_SIMPLIFIED;
            context.forbear.base_style.text_direction = .LEFT_TO_RIGHT;
            grapheme_navigation_case("Chinese", "你好世界", s64.[0, 3, 6, 9, 12]);
            context.forbear.base_style.language = .JAPANESE;
            grapheme_navigation_case(
                "Japanese, か + combining dakuten",
                "\u304B\u3099な",
                s64.[0, 6, 9],
            );
            context.forbear.base_style.font = *noto_sans_kr;
            context.forbear.base_style.language = .KOREAN;
            context.forbear.base_style.text_direction = .LEFT_TO_RIGHT;
            grapheme_navigation_case("Korean, precomposed", "한국어", s64.[0, 3, 6, 9]);
            grapheme_navigation_case(
                "Korean, decomposed jamo",
                "\u1100\u1161\u11A8\u1102\u1161",
                s64.[0, 9, 15],
            );
            // TO-DO: Once we support right to left text properly, we shuold bring these back.
            // context.forbear.base_style.font = *noto_sans_arabic;
            // context.forbear.base_style.language = .ARABIC;
            // context.forbear.base_style.text_direction = .RIGHT_TO_LEFT;
            // grapheme_arrows_case("Arabic", "مرحبا", s64.[0, 2, 4, 6, 8, 10]);
            // grapheme_arrows_case("Arabic with harakat", "مَرْحَبًا", s64.[0, 4, 8, 12, 16, 18]);
            // context.forbear.base_style.font = *noto_sans_hebrew;
            // context.forbear.base_style.language = .HEBREW;
            // context.forbear.base_style.text_direction = .RIGHT_TO_LEFT;
            // grapheme_arrows_case("Hebrew with niqqud", "שָׁלוֹם", s64.[0, 6, 8, 12, 14]);
            context.forbear.base_style.font = *noto_sans_devanagari;
            context.forbear.base_style.language = .HINDI;
            context.forbear.base_style.text_direction = .LEFT_TO_RIGHT;
            grapheme_navigation_case("Devanagari conjuncts", "नमस्ते", s64.[0, 3, 6, 18]);
            context.forbear.base_style.font = *noto_sans_thai;
            context.forbear.base_style.language = .THAI;
            context.forbear.base_style.text_direction = .LEFT_TO_RIGHT;
            grapheme_navigation_case("Thai with stacked marks", "ที่นี่", s64.[0, 9, 18]);
            context.forbear.base_style.font = *noto_emoji;
            context.forbear.base_style.language = .DONT_KNOW;
            context.forbear.base_style.text_direction = .LEFT_TO_RIGHT;
            grapheme_navigation_case("Emoji, skin tone", "a👍🏽b", s64.[0, 1, 9, 10]);
            grapheme_navigation_case("Emoji, ZWJ family", "a👨‍👩‍👧b", s64.[0, 1, 19, 20]);
            grapheme_navigation_case("Emoji, flag", "a🇧🇷b", s64.[0, 1, 9, 10]);
            grapheme_navigation_case("Emoji, keycap", "a1️⃣b", s64.[0, 1, 8, 9]);

            context.forbear.base_style.font = *inter;
            context.forbear.base_style.language = .ENGLISH;
            context.forbear.base_style.text_direction = .LEFT_TO_RIGHT;
        });
        describe("option/control arrow left/right move by words", #code {
            word_navigation_case :: (description: string, text: string, word_starts: []s64, word_ends: []s64, $bindings_os: Operating_System_Tag) {
                test(description, #code {
                    selection := Selection_State.{ cursor = text.count, selection_anchor = text.count };
                    // TO-DO: Test each operating system's bindings without having to run these in
                    // the other operating systems.
                    #if bindings_os == .MACOS {
                        hold(Key.SHIFT_LEFT, Key.OPTION_LEFT);
                    } else {
                        hold(Key.SHIFT_LEFT, Key.CONTROL_LEFT);
                    }
                    frame(#code {
                        Selectable_Text(*selection, text, bindings_os);
                    });
                    i := word_starts.count - 1;
                    while selection.cursor > 0 && i >= 0 {
                        frame(#code {
                            assert(
                                selection.cursor == word_starts[i],
                                "wrongly moved to % whereas we expected %",
                                selection.cursor,
                                word_starts[i]
                            );

                            press(Key.ARROW_LEFT);
                            Selectable_Text(*selection, text, bindings_os);
                            assert(
                                selection.cursor == word_starts[i - 1],
                                "wrongly moved to % whereas we expected %",
                                selection.cursor,
                                word_starts[i - 1]
                            );
                        });
                        i -= 1;
                    }
                    assert(i == 0);

                    i = 0;
                    while selection.cursor < text.count && i < word_ends.count {
                        frame(#code {
                            assert(
                                selection.cursor == word_ends[i],
                                "wrongly moved to % whereas we expected %",
                                selection.cursor,
                                word_ends[i]
                            );

                            press(Key.ARROW_RIGHT);
                            Selectable_Text(*selection, text, bindings_os);
                            assert(
                                selection.cursor == word_ends[i + 1],
                                "wrongly moved to % whereas we expected %",
                                selection.cursor,
                                word_ends[i + 1]
                            );
                        });
                        i += 1;
                    }
                    assert(i == word_ends.count - 1);
                });
            }
            run :: ($bindings_os: Operating_System_Tag) {
                describe(tprint("%", bindings_os), #code {
                    word_navigation_case(
                        "Latin",
                        "hello world",
                        s64.[0, 6, 11],
                        s64.[0, 5, 11],
                        bindings_os
                    );
                    word_navigation_case(
                        "Latin, precomposed accents",
                        "café crème",
                        s64.[0, 6, 12],
                        s64.[0, 5, 12],
                        bindings_os
                    );
                    word_navigation_case(
                        "Latin, combining accents",
                        "cafe\u0301 cre\u0300me",
                        s64.[0, 7, 14],
                        s64.[0, 6, 14],
                        bindings_os,
                    );
                    word_navigation_case(
                        "Latin, several spaces",
                        "hello   world",
                        s64.[0, 8, 13],
                        s64.[0, 5, 13],
                        bindings_os,
                    );
                    word_navigation_case(
                        "Latin, apostrophe inside a word",
                        "don't stop",
                        s64.[0, 6, 10],
                        s64.[0, 5, 10],
                        bindings_os,
                    );
                    context.forbear.base_style.font = *noto_sans_jp;
                    context.forbear.base_style.language = .CHINESE_SIMPLIFIED;
                    context.forbear.base_style.text_direction = .LEFT_TO_RIGHT;
                    word_navigation_case(
                        "Chinese, every ideograph is a word",
                        "你好世界",
                        s64.[0, 3, 6, 9, 12],
                        s64.[0, 3, 6, 9, 12],
                        bindings_os,
                    );
                    context.forbear.base_style.language = .JAPANESE;
                    word_navigation_case(
                        "Japanese, katakana run is one word",
                        "東京タワー",
                        s64.[0, 3, 6, 15],
                        s64.[0, 3, 6, 15],
                        bindings_os,
                    );
                    context.forbear.base_style.font = *noto_sans_kr;
                    context.forbear.base_style.language = .KOREAN;
                    context.forbear.base_style.text_direction = .LEFT_TO_RIGHT;
                    word_navigation_case(
                        "Korean, precomposed",
                        "안녕 세계",
                        s64.[0, 7, 13],
                        s64.[0, 6, 13],
                        bindings_os,
                    );
                    word_navigation_case(
                        "Korean, decomposed jamo",
                        "\u1100\u1161\u11A8 \u1102\u1161",
                        s64.[0, 10, 16],
                        s64.[0, 9, 16],
                        bindings_os,
                    );
                    // TO-DO: Once we support right to left text properly, we shuold bring these back.
                    // context.forbear.base_style.font = *noto_sans_arabic;
                    // context.forbear.base_style.language = .ARABIC;
                    // context.forbear.base_style.text_direction = .RIGHT_TO_LEFT;
                    // word_navigation_case("Arabic", "مرحبا بالعالم", s64.[0, 11, 25], s64.[0, 10, 25], bindings_os);
                    // context.forbear.base_style.font = *noto_sans_hebrew;
                    // context.forbear.base_style.language = .HEBREW;
                    // context.forbear.base_style.text_direction = .RIGHT_TO_LEFT;
                    // word_navigation_case("Hebrew with niqqud", "שָׁלוֹם עוֹלָם", s64.[0, 15, 27], s64.[0, 14, 27], bindings_os);
                    context.forbear.base_style.font = *noto_sans_devanagari;
                    context.forbear.base_style.language = .HINDI;
                    context.forbear.base_style.text_direction = .LEFT_TO_RIGHT;
                    word_navigation_case(
                        "Devanagari",
                        "नमस्ते दुनिया",
                        s64.[0, 19, 37],
                        s64.[0, 18, 37],
                        bindings_os,
                    );
                    context.forbear.base_style.font = *noto_emoji;
                    context.forbear.base_style.language = .DONT_KNOW;
                    context.forbear.base_style.text_direction = .LEFT_TO_RIGHT;
                    word_navigation_case(
                        "Emoji between words",
                        "hi 👋 there",
                        s64.[0, 3, 8, 13],
                        s64.[0, 2, 7, 13],
                        bindings_os,
                    );
                    word_navigation_case(
                        "Emoji, ZWJ family between words",
                        "hi 👨‍👩‍👧 there",
                        s64.[0, 3, 22, 27],
                        s64.[0, 2, 21, 27],
                        bindings_os,
                    );

                    context.forbear.base_style.font = *inter;
                    context.forbear.base_style.language = .ENGLISH;
                    context.forbear.base_style.text_direction = .LEFT_TO_RIGHT;
                });
            }

            run(.WINDOWS);
            run(.MACOS);
            run(.LINUX);
        });
        /*
        cases that we need to test:
        - command arrow up, command arrow down ensuring it goes to the start and end of the text;
        - ctrl home, ctrl end doing the same as the above in Windows and Linux;
        - command arrow left, command arrow right ensuring it doesn't leave the line;
        - arrow up should go to the start of the first line when close, arrow down should do the
          respecitve same;
        - home and end staying in the line on Windows/Linux (is this the wanted behavior?);
        - home and end doing what's to be expected of macOS;
        - arrow up, arrow down, ensuring the glyph alignment remains;
        - arrow right to get to the end of a line should remain in the line (cursor affinity is
          enabled);
        - arrow right after the end of a line should disable cursor affinity, but not move the
          cursor;
        - test single click, double click and triple click;
        - test single click, double click and triple click mouse dragging;
        */
    });

    test("only the last array in a node pool grows in place, and its neighbors survive", #code {
        parent := open_element(Style.{}, "node pool growth");
        first  := state([..]s64);
        second := state([..]s64);
        for 0..7  array_add(first, it);
        for 0..7  array_add(second, 100 + it);
        second_data := second.data;
        for 8..15  array_add(second, 100 + it);
        for 8..15  array_add(first, it);
        close_element(parent);
        assert(second.data == second_data, "expected the last array in the pool to grow in place");
        assert(   first.count == 16
               && second.count == 16, "expected 16 items in each, got % and %", first.count, second.count);
        for first.*   assert(it == it_index, "first[%]: expected %, got %", it_index, it_index, it);
        for second.*  assert(it == 100 + it_index, "second[%]: expected %, got %", it_index, 100 + it_index, it);
    });

    describe("clipping", #code {
        previous_scale  := window.scale;
        previous_width  := window.width;
        previous_height := window.height;
        window.scale  = 1.5;
        window.width  = 1200;
        window.height = 900;
        defer {
            window.scale  = previous_scale;
            window.width  = previous_width;
            window.height = previous_height;
        }

        scissor_of :: (intervals: []Clipping_Interval, instance: s64) -> Vector4 {
            for intervals  if it.start <= instance && instance < it.start + it.count  return it.rectangle;
            assert(false, "instance % is in no clipping interval", instance);
            return .{};
        }

        test("a sibling after a hidden subtree gets its parent's clip", #code {
            element({ translate = .{100, 50}, width = fixed(200), height = fixed(100), overflow = .HIDDEN }, #code {
                element({ placement = relative(.{20, 20}), width = fixed(40), height = fixed(40), overflow = .HIDDEN }, #code {
                    element({ width = fixed(10), height = fixed(10) });
                });
                element({ width = fixed(10), height = fixed(10) });
            });
            layout();
            _, intervals := gather_draw_instances();
            expected :: Vector4.{150, 675, 300, 150};
            scissor := scissor_of(intervals, 3);
            assert(scissor == expected, "expected %, got %", expected, scissor);
        });

        test("a node that isn't hidden passes its hidden ancestor's clip to its children", #code {
            element({ translate = .{100, 50}, width = fixed(200), height = fixed(100), overflow = .HIDDEN }, #code {
                element({ placement = relative(.{150, 60}), width = fixed(100), height = fixed(80) }, #code {
                    element({ width = fixed(10), height = fixed(10) });
                });
            });
            layout();
            _, intervals := gather_draw_instances();
            expected :: Vector4.{150, 675, 300, 150};
            scissor := scissor_of(intervals, 2);
            assert(scissor == expected, "expected %, got %", expected, scissor);
        });

        test("nested hidden nodes clip their children to where both overlap", #code {
            element({ translate = .{100, 50}, width = fixed(200), height = fixed(100), overflow = .HIDDEN }, #code {
                element({ placement = relative(.{150, 60}), width = fixed(100), height = fixed(80), overflow = .HIDDEN }, #code {
                    element({ width = fixed(10), height = fixed(10) });
                });
            });
            layout();
            _, intervals := gather_draw_instances();
            expected :: Vector4.{375, 675, 75, 60};
            scissor := scissor_of(intervals, 2);
            assert(scissor == expected, "expected %, got %", expected, scissor);
        });

        test("a root node is clipped to the whole framebuffer", #code {
            element({ width = fixed(10), height = fixed(10) });
            layout();
            _, intervals := gather_draw_instances();
            expected :: Vector4.{0, 0, 1200, 900};
            scissor := scissor_of(intervals, 0);
            assert(scissor == expected, "expected %, got %", expected, scissor);
        });

        test("a hidden node's own instance stays in its parent's run", #code {
            element({ translate = .{100, 50}, width = fixed(200), height = fixed(100), overflow = .HIDDEN }, #code {
                element({ width = fixed(10), height = fixed(10) });
                element({ placement = relative(.{50, 20}), width = fixed(40), height = fixed(40), overflow = .HIDDEN });
                element({ width = fixed(10), height = fixed(10) });
            });
            layout();
            _, intervals := gather_draw_instances();
            expected :: Vector4.{150, 675, 300, 150};
            assert(   intervals.count == 2
                   && intervals[1].start == 1
                   && intervals[1].count == 3
                   && intervals[1].rectangle == expected, "expected the outer node and one run of 3 instances clipped to %, got %", expected, intervals);
        });

        test("a child with a higher z than its hidden parent is still clipped by it", #code {
            element({ translate = .{100, 50}, width = fixed(200), height = fixed(100), overflow = .HIDDEN }, #code {
                element({ placement = relative(.{150, 60}), width = fixed(100), height = fixed(80), z_index = 2 });
            });
            element({ width = fixed(10), height = fixed(10) });
            layout();
            _, intervals := gather_draw_instances();
            above := scissor_of(intervals, 2);
            root  := scissor_of(intervals, 1);
            expected_above :: Vector4.{150, 675, 300, 150};
            expected_root  :: Vector4.{0, 0, 1200, 900};
            assert(above == expected_above, "the child above: expected %, got %", expected_above, above);
            assert(root == expected_root, "the root after it: expected %, got %", expected_root, root);
        });

        test("text inside a hidden node is clipped to it in one run, glyphs included", #code {
            element({ translate = .{100, 50}, width = fixed(20), height = fixed(10), overflow = .HIDDEN }, #code {
                text("abc");
            });
            layout();
            _, intervals := gather_draw_instances();
            expected :: Vector4.{150, 810, 30, 15};
            assert(   intervals.count == 2
                   && intervals[0].rectangle == Vector4.{0, 0, 1200, 900}
                   && intervals[1].start == 1
                   && intervals[1].count == 4
                   && intervals[1].rectangle == expected, "expected the outer node unclipped, then the text node and its 3 glyphs clipped to %, got %", expected, intervals);
        });

        test("the scissor covers every pixel the clip touches, from the bottom of the framebuffer", #code {
            element({ translate = .{100.4, 50.4}, width = fixed(99.8), height = fixed(39.8), overflow = .HIDDEN }, #code {
                element({ width = fixed(10), height = fixed(10) });
            });
            layout();
            _, intervals := gather_draw_instances();
            expected :: Vector4.{150, 764, 151, 61};
            scissor := scissor_of(intervals, 1);
            assert(scissor == expected, "expected %, got %", expected, scissor);
        });

        test("content of a hidden node outside its parent's clip draws nothing", #code {
            element({ width = fixed(10), height = fixed(10), z_index = 1 });
            element({ translate = .{100, 50}, width = fixed(200), height = fixed(100), overflow = .HIDDEN }, #code {
                element({ placement = relative(.{300, 0}), width = fixed(40), height = fixed(40), overflow = .HIDDEN }, #code {
                    element({ width = fixed(10), height = fixed(10), z_index = 1 });
                });
            });
            layout();
            _, intervals := gather_draw_instances();
            tree := context.forbear.node_trees[context.forbear.frame % 2];
            assert(tree[2].clipping_rectangle.z == 0, "expected the hidden node's clip to be 0 wide, got %", tree[2].clipping_rectangle);
            scissor := scissor_of(intervals, 3);
            assert(scissor.z == 0 || scissor.w == 0, "expected the child to be drawn with an empty scissor, got %", scissor);
        });
    });
}