//! Atlassian Document Format -> the HTML `System.Description` and ADO comments render.
//! Media is skipped: attachments are not carried over (ADR 0024).

use serde_json::Value;

pub fn to_html(doc: &Value) -> String {
    let mut out = String::new();
    render(doc, &mut out);
    out.trim().to_string()
}

fn render(n: &Value, out: &mut String) {
    let children = |out: &mut String| {
        for c in n["content"].as_array().into_iter().flatten() {
            render(c, out);
        }
    };
    let wrap = |tag: &str, out: &mut String| {
        out.push_str(&format!("<{tag}>"));
        children(out);
        out.push_str(&format!("</{tag}>"));
    };
    match n["type"].as_str().unwrap_or_default() {
        "paragraph" => wrap("p", out),
        "heading" => {
            let level = n["attrs"]["level"].as_u64().unwrap_or(1).clamp(1, 6);
            wrap(&format!("h{level}"), out);
        }
        "bulletList" => wrap("ul", out),
        "orderedList" => wrap("ol", out),
        "listItem" => wrap("li", out),
        "blockquote" => wrap("blockquote", out),
        "codeBlock" => {
            out.push_str("<pre><code>");
            children(out);
            out.push_str("</code></pre>");
        }
        "rule" => out.push_str("<hr/>"),
        "hardBreak" => out.push_str("<br/>"),
        "text" => out.push_str(&marks(
            n["text"].as_str().unwrap_or_default(),
            n["marks"].as_array(),
        )),
        "mention" => {
            out.push_str(&escape(&attr(n, "text").unwrap_or_else(|| {
                format!("@{}", attr(n, "id").unwrap_or_default())
            })))
        }
        "emoji" => out.push_str(&escape(
            &attr(n, "text")
                .or_else(|| attr(n, "shortName"))
                .unwrap_or_default(),
        )),
        "inlineCard" => {
            let u = escape(&attr(n, "url").unwrap_or_default());
            out.push_str(&format!("<a href=\"{u}\">{u}</a>"));
        }
        // doc, media*, tables and anything newer: their children only.
        _ => children(out),
    }
}

fn marks(text: &str, marks: Option<&Vec<Value>>) -> String {
    let mut s = escape(text);
    for m in marks.into_iter().flatten() {
        s = match m["type"].as_str().unwrap_or_default() {
            "strong" => format!("<strong>{s}</strong>"),
            "em" => format!("<em>{s}</em>"),
            "code" => format!("<code>{s}</code>"),
            "strike" => format!("<s>{s}</s>"),
            "underline" => format!("<u>{s}</u>"),
            "link" => format!(
                "<a href=\"{}\">{s}</a>",
                escape(m["attrs"]["href"].as_str().unwrap_or_default())
            ),
            _ => s,
        };
    }
    s
}

fn attr(n: &Value, key: &str) -> Option<String> {
    n["attrs"][key]
        .as_str()
        .filter(|s| !s.is_empty())
        .map(str::to_string)
}

pub fn escape(s: &str) -> String {
    s.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn paragraphs_lists_marks_and_escaping_render_as_html() {
        let doc = json!({"type": "doc", "content": [
            {"type": "heading", "attrs": {"level": 2}, "content": [{"type": "text", "text": "Plan"}]},
            {"type": "paragraph", "content": [
                {"type": "text", "text": "a < b", "marks": [{"type": "strong"}]},
                {"type": "hardBreak"},
                {"type": "text", "text": "docs", "marks": [{"type": "link", "attrs": {"href": "https://x.test/?a=1&b=2"}}]},
            ]},
            {"type": "bulletList", "content": [
                {"type": "listItem", "content": [{"type": "paragraph", "content": [{"type": "text", "text": "one"}]}]},
            ]},
            {"type": "mediaSingle", "content": [{"type": "media", "attrs": {"id": "x"}}]},
        ]});
        assert_eq!(
            to_html(&doc),
            "<h2>Plan</h2><p><strong>a &lt; b</strong><br/>\
             <a href=\"https://x.test/?a=1&amp;b=2\">docs</a></p><ul><li><p>one</p></li></ul>"
        );
    }

    #[test]
    fn a_null_description_is_empty() {
        assert_eq!(to_html(&Value::Null), "");
    }
}
