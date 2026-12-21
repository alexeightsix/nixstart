//! Markdown: parsed into blocks (parse.rs), then drawn.

use std::ops::Range;

use gpui::{
    AnyElement, FontStyle, FontWeight, HighlightStyle, SharedString, StrikethroughStyle, div, prelude::*, px, rgb, rgba,
};

use crate::{OnClick, Tip, theme::*};

mod parse;
pub use parse::{Block, Kind, Mark, parse};

/// One block's text as the caller draws it (selectable, with links): the
/// block's index, its text, styles and links.
pub type TextOf<'a> =
    &'a dyn Fn(usize, SharedString, Vec<(Range<usize>, HighlightStyle)>, Vec<(Range<usize>, String)>) -> AnyElement;

/// Markdown's blocks: headings, paragraphs, lists, quotes, rules, and code
/// in a card with its language and a copy button.
pub fn markdown(blocks: &[Block], text: TextOf, copy_code: &dyn Fn(String) -> OnClick) -> impl IntoElement {
    let blocks = blocks.iter().enumerate().map(|(i, block)| match block {
        Block::Text { kind, text: t, marks } => {
            let (styles, links) = styles(marks);
            let body = text(i, t.clone().into(), styles, links);
            match kind {
                Kind::Paragraph => div().child(body),
                Kind::Heading(level) => div()
                    .font_weight(FontWeight::SEMIBOLD)
                    .when(*level == 1, |d| d.text_lg())
                    .when(*level == 2, |d| d.text_base())
                    .when(*level > 2, |d| d.text_color(rgb(SUBTLE)))
                    .pt_1()
                    .child(body),
                Kind::Quote => div().border_l_2().border_color(iris(0x55)).pl_3().text_color(rgb(SUBTLE)).child(body),
                Kind::Item { depth } => div().pl(px(16. * depth.saturating_sub(1) as f32)).child(body),
            }
            .into_any_element()
        }
        Block::Code { lang, text: code, colors } => {
            let styles =
                colors.iter().map(|(r, c)| (r.clone(), HighlightStyle { color: Some(rgb(*c).into()), ..Default::default() }));
            let label = if lang.is_empty() { SharedString::default() } else { lang.clone().into() };
            let copy = copy_code(code.clone());
            div()
                .flex()
                .flex_col()
                .rounded_lg()
                .bg(rgba(0x00000040))
                .border_1()
                .border_color(white(0x0a))
                .overflow_hidden()
                .child(
                    div()
                        .flex()
                        .items_center()
                        .justify_between()
                        .px_3()
                        .py_1()
                        .bg(white(0x05))
                        .text_xs()
                        .text_color(rgb(MUTED))
                        .child(label)
                        .child(
                            div()
                                .id(("copy-code", i))
                                .font_family(MONO)
                                .cursor_pointer()
                                .hover(|d| d.text_color(rgb(TEXT)))
                                .tip("Copy code")
                                .on_click(move |_, window, cx| copy(window, cx))
                                .child("󰆏"),
                        ),
                )
                .child(
                    div()
                        .px_3()
                        .py_2()
                        .font_family(MONO)
                        .text_xs()
                        .line_height(gpui::relative(1.5))
                        .child(text(i, code.clone().into(), styles.collect(), Vec::new())),
                )
                .into_any_element()
        }
        Block::Rule => div().h(px(1.)).my_1().bg(white(0x14)).into_any_element(),
    });
    div().flex().flex_col().gap_2().children(blocks)
}

/// A text block's marks as styles, and its links apart.
fn styles(marks: &[(Range<usize>, Mark)]) -> (Vec<(Range<usize>, HighlightStyle)>, Vec<(Range<usize>, String)>) {
    let mut styles = Vec::new();
    let mut links = Vec::new();
    for (range, mark) in marks {
        let style = match mark {
            Mark::Strong => HighlightStyle { font_weight: Some(FontWeight::SEMIBOLD), ..Default::default() },
            Mark::Emphasis => HighlightStyle { font_style: Some(FontStyle::Italic), ..Default::default() },
            Mark::Code => HighlightStyle {
                color: Some(rgb(ROSE).into()),
                background_color: Some(white(0x10).into()),
                ..Default::default()
            },
            Mark::Strike => HighlightStyle {
                strikethrough: Some(StrikethroughStyle { thickness: px(1.), color: None }),
                color: Some(rgb(MUTED).into()),
                ..Default::default()
            },
            Mark::Link(url) => {
                links.push((range.clone(), url.clone()));
                continue;
            }
        };
        styles.push((range.clone(), style));
    }
    (styles, links)
}
