//! Lightweight zero-dependency XML/RSS/Atom/Sparkle parser.

use std::collections::BTreeMap;

#[derive(Debug, Clone)]
pub struct XmlNode {
    pub tag: String,
    pub attrs: BTreeMap<String, String>,
    pub text: String,
    pub children: Vec<XmlNode>,
}

impl XmlNode {
    pub fn local_name(&self) -> &str {
        self.tag
            .rsplit_once(':')
            .map(|(_, local)| local)
            .unwrap_or(self.tag.as_str())
    }

    pub fn attr(&self, name: &str) -> Option<&str> {
        if let Some(v) = self.attrs.get(name) {
            return Some(v.as_str());
        }
        // Fallback match ignoring namespace prefix if requested without prefix.
        if !name.contains(':') {
            for (k, v) in &self.attrs {
                if k.eq_ignore_ascii_case(name) {
                    return Some(v.as_str());
                }
            }
        }
        None
    }

    pub fn attr_local(&self, local: &str) -> Option<&str> {
        for (k, v) in &self.attrs {
            let l = k.rsplit_once(':').map(|(_, x)| x).unwrap_or(k.as_str());
            if l.eq_ignore_ascii_case(local) {
                return Some(v.as_str());
            }
        }
        None
    }

    pub fn child(&self, name: &str) -> Option<&XmlNode> {
        self.children.iter().find(|c| {
            c.tag.eq_ignore_ascii_case(name) || c.local_name().eq_ignore_ascii_case(name)
        })
    }

    pub fn child_text(&self, name: &str) -> Option<String> {
        let c = self.child(name)?;
        let t = c.text.trim();
        if t.is_empty() {
            None
        } else {
            Some(t.to_string())
        }
    }

    pub fn find_all<'a>(&'a self, name: &str, out: &mut Vec<&'a XmlNode>) {
        if self.tag.eq_ignore_ascii_case(name) || self.local_name().eq_ignore_ascii_case(name) {
            out.push(self);
        }
        for c in &self.children {
            c.find_all(name, out);
        }
    }
}

pub fn decode_entities(s: &str) -> String {
    if !s.contains('&') {
        return s.to_string();
    }
    let mut out = String::with_capacity(s.len());
    let bytes = s.as_bytes();
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'&' {
            if let Some(semi_rel) = s[i..].find(';') {
                if semi_rel <= 12 {
                    let ent = &s[i + 1..i + semi_rel];
                    let decoded = match ent {
                        "amp" => Some('&'),
                        "lt" => Some('<'),
                        "gt" => Some('>'),
                        "quot" => Some('"'),
                        "apos" => Some('\''),
                        _ if ent.starts_with("#x") || ent.starts_with("#X") => {
                            u32::from_str_radix(&ent[2..], 16)
                                .ok()
                                .and_then(char::from_u32)
                        }
                        _ if ent.starts_with('#') => {
                            ent[1..].parse::<u32>().ok().and_then(char::from_u32)
                        }
                        _ => None,
                    };
                    if let Some(ch) = decoded {
                        out.push(ch);
                        i += semi_rel + 1;
                        continue;
                    }
                }
            }
        }
        let ch = s[i..].chars().next().unwrap();
        out.push(ch);
        i += ch.len_utf8();
    }
    out
}

pub fn parse(input: &str) -> Result<XmlNode, String> {
    let mut p = XmlParser { s: input, pos: 0 };
    let mut root = XmlNode {
        tag: "__root__".to_string(),
        attrs: BTreeMap::new(),
        text: String::new(),
        children: Vec::new(),
    };
    p.parse_children(&mut root, None);
    if root.children.len() == 1 {
        Ok(root.children.remove(0))
    } else if !root.children.is_empty() {
        Ok(root)
    } else {
        Err("Empty XML document".to_string())
    }
}

struct XmlParser<'a> {
    s: &'a str,
    pos: usize,
}

impl<'a> XmlParser<'a> {
    fn rest(&self) -> &'a str {
        &self.s[self.pos..]
    }

    fn starts_with(&self, pat: &str) -> bool {
        self.rest().starts_with(pat)
    }

    fn skip_ws(&mut self) {
        while let Some(ch) = self.rest().chars().next() {
            if ch.is_whitespace() {
                self.pos += ch.len_utf8();
            } else {
                break;
            }
        }
    }

    fn parse_children(&mut self, parent: &mut XmlNode, closing_tag: Option<&str>) {
        while self.pos < self.s.len() {
            if self.starts_with("<!--") {
                if let Some(end) = self.rest().find("-->") {
                    self.pos += end + 3;
                } else {
                    self.pos = self.s.len();
                }
            } else if self.starts_with("<![CDATA[") {
                self.pos += 9;
                if let Some(end) = self.rest().find("]]>") {
                    parent.text.push_str(&self.rest()[..end]);
                    self.pos += end + 3;
                } else {
                    parent.text.push_str(self.rest());
                    self.pos = self.s.len();
                }
            } else if self.starts_with("<?") {
                if let Some(end) = self.rest().find("?>") {
                    self.pos += end + 2;
                } else {
                    self.pos = self.s.len();
                }
            } else if self.starts_with("<!") {
                if let Some(end) = self.rest().find('>') {
                    self.pos += end + 1;
                } else {
                    self.pos = self.s.len();
                }
            } else if self.starts_with("</") {
                self.pos += 2;
                let tag_end = self.rest().find('>').unwrap_or(self.rest().len());
                let found_tag = self.rest()[..tag_end].trim();
                self.pos += (tag_end + 1).min(self.rest().len());
                if let Some(expected) = closing_tag {
                    if found_tag.eq_ignore_ascii_case(expected) {
                        return;
                    }
                    // Mismatched close tag (tolerant for sloppy feeds): stop if it's our local name.
                    let exp_local = expected.rsplit_once(':').map(|(_, l)| l).unwrap_or(expected);
                    let fnd_local = found_tag.rsplit_once(':').map(|(_, l)| l).unwrap_or(found_tag);
                    if exp_local.eq_ignore_ascii_case(fnd_local) {
                        return;
                    }
                }
            } else if self.starts_with("<") {
                if let Some(child) = self.parse_element() {
                    parent.children.push(child);
                }
            } else {
                let next_lt = self.rest().find('<').unwrap_or(self.rest().len());
                let chunk = &self.rest()[..next_lt];
                parent.text.push_str(&decode_entities(chunk));
                self.pos += next_lt;
            }
        }
    }

    fn parse_element(&mut self) -> Option<XmlNode> {
        self.pos += 1; // '<'
        let tag = self.read_name();
        if tag.is_empty() {
            return None;
        }
        let mut attrs = BTreeMap::new();
        let mut self_closing = false;

        loop {
            self.skip_ws();
            if self.pos >= self.s.len() {
                break;
            }
            if self.starts_with("/>") {
                self.pos += 2;
                self_closing = true;
                break;
            }
            if self.starts_with(">") {
                self.pos += 1;
                break;
            }
            let attr_name = self.read_name();
            if attr_name.is_empty() {
                // Advance safely past unexpected byte
                if let Some(ch) = self.rest().chars().next() {
                    self.pos += ch.len_utf8();
                } else {
                    break;
                }
                continue;
            }
            self.skip_ws();
            let val = if self.starts_with("=") {
                self.pos += 1;
                self.skip_ws();
                self.read_attr_value()
            } else {
                String::new()
            };
            attrs.insert(attr_name, decode_entities(&val));
        }

        let mut node = XmlNode {
            tag: tag.clone(),
            attrs,
            text: String::new(),
            children: Vec::new(),
        };
        if !self_closing {
            self.parse_children(&mut node, Some(&tag));
        }
        Some(node)
    }

    fn read_name(&mut self) -> String {
        let start = self.pos;
        while let Some(ch) = self.rest().chars().next() {
            if ch.is_alphanumeric() || matches!(ch, '_' | '-' | ':' | '.') {
                self.pos += ch.len_utf8();
            } else {
                break;
            }
        }
        self.s[start..self.pos].to_string()
    }

    fn read_attr_value(&mut self) -> String {
        let Some(quote) = self.rest().chars().next() else {
            return String::new();
        };
        if quote == '"' || quote == '\'' {
            self.pos += 1;
            let start = self.pos;
            if let Some(end) = self.rest().find(quote) {
                let val = self.s[start..start + end].to_string();
                self.pos += end + 1;
                val
            } else {
                let val = self.rest().to_string();
                self.pos = self.s.len();
                val
            }
        } else {
            let start = self.pos;
            while let Some(ch) = self.rest().chars().next() {
                if ch.is_whitespace() || ch == '>' || ch == '/' {
                    break;
                }
                self.pos += ch.len_utf8();
            }
            self.s[start..self.pos].to_string()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_sparkle_appcast() {
        let xml = r#"<?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>
            <item>
              <title>Version 1.4.2</title>
              <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
              <description><![CDATA[<p>Bug fixes &amp; speed</p>]]></description>
              <enclosure url="https://example.com/App-1.4.2.dmg"
                         sparkle:version="165"
                         sparkle:shortVersionString="1.4.2"
                         length="12345" />
            </item>
          </channel>
        </rss>"#;
        let doc = parse(xml).unwrap();
        let mut items = Vec::new();
        doc.find_all("item", &mut items);
        assert_eq!(items.len(), 1);
        let enc = items[0].child("enclosure").unwrap();
        assert_eq!(enc.attr("url"), Some("https://example.com/App-1.4.2.dmg"));
        assert_eq!(enc.attr("sparkle:shortVersionString"), Some("1.4.2"));
        assert_eq!(enc.attr("sparkle:version"), Some("165"));
        assert_eq!(
            items[0].child_text("minimumSystemVersion").as_deref(),
            Some("13.0")
        );
    }
}
