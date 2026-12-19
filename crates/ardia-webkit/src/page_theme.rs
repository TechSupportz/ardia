const TINTED_PAGES: [ardia_theme::ProfileColor; 8] = [
    ardia_theme::ProfileColor::Plum,
    ardia_theme::ProfileColor::Blue,
    ardia_theme::ProfileColor::Purple,
    ardia_theme::ProfileColor::Pink,
    ardia_theme::ProfileColor::Red,
    ardia_theme::ProfileColor::Orange,
    ardia_theme::ProfileColor::Yellow,
    ardia_theme::ProfileColor::Neutral,
];

fn page_swatch(key: &str) -> Option<(f64, f64, f64)> {
    let color = TINTED_PAGES.into_iter().find(|c| c.key() == key)?;
    let [r, g, b, _] = color.spec().swatch.to_u8();
    Some((f64::from(r), f64::from(g), f64::from(b)))
}

pub fn theme_variables(name: Option<&str>) -> String {
    let key = if name == Some("incognito") {
        "neutral"
    } else {
        name.unwrap_or("")
    };
    let Some(mut c) = page_swatch(key) else {
        return String::new();
    };
    if key == "neutral" {
        let y = (c.0 * 0.2126 + c.1 * 0.7152 + c.2 * 0.0722).round();
        c = (y, y, y);
    }
    let mix = |target: (f64, f64, f64), t: f64| {
        let channel = |a: f64, b: f64| (a + (b - a) * t).round() as i64;
        format!(
            "rgb({} {} {}",
            channel(c.0, target.0),
            channel(c.1, target.1),
            channel(c.2, target.2)
        )
    };
    let black = (0.0, 0.0, 0.0);
    let paper = (247.0, 245.0, 238.0);
    let light_bg = mix(paper, 0.88);
    let dark_bg = mix(black, 0.82);
    let light_text = mix(black, 0.8);
    let dark_text = mix(paper, 0.9);
    let rule = |name: &str, light: &str, dark: &str| format!("{name}:light-dark({light}),{dark}))");
    [
        rule("--bg", &light_bg, &dark_bg),
        rule("--text", &light_text, &dark_text),
        rule(
            "--text-2",
            &format!("{light_text} / .68"),
            &format!("{dark_text} / .68"),
        ),
        rule(
            "--text-3",
            &format!("{light_text} / .46"),
            &format!("{dark_text} / .45"),
        ),
        rule("--primary", &mix(black, 0.66), &mix(paper, 0.6)),
        rule("--primary-text", &light_bg, &dark_bg),
    ]
    .join(";")
}
