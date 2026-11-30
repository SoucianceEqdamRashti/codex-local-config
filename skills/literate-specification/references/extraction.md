# Deterministic extraction

Each formal output begins with an explicit definition fence and may have ordered append fences later in the same Markdown file.

````markdown
```quint generated/Example.qnt =
module Example {
```

```quint generated/Example.qnt +=
  val example = 1
}
```
````

Allowed fence languages are `quint` for `.qnt`, `tla` for `.tla`, and `tlacfg` for `.cfg`. Use top-level backtick or tilde fences. A plain language fence is illustrative. Other Markdown fences are skipped as whole blocks. Portable relative paths use forward slashes and simple ASCII segments. Keep fragments in source order. The first definition of a path determines its inventory order. Encoding is UTF-8 without BOM, line endings are LF, and whitespace within each code line is preserved.

```powershell
& ./scripts/Export-LiterateModel.ps1 -Specification $markdown -OutputRoot $generated
& ./scripts/Export-LiterateModel.ps1 -Specification $markdown -OutputRoot $generated -Check
```

Use a dedicated output directory per model. The exporter checks every specified destination before creating any file. Existing identical bytes are accepted. Different bytes, missing outputs in check mode, conflicting directives, and reparse points fail. The exporter never replaces or removes files. After an intentional source change, regenerate into a fresh output directory and review and promote the new bytes in the project workflow. Update the manifest and invalidate prior evidence. Remove obsolete outputs through normal reviewed source control. The extractor does not inventory unrelated extra files in the output directory. Review the directory as part of promotion.

The parser accepts a constrained Markdown subset. Keep definitions out of lists, block quotes, HTML containers, and unmarked illustrative fences. No macros, interpolation, inclusion, or stitch-back are evaluated. Use a trusted workspace with a single writer. Files are created with an exclusive move after preflight. There is no multi-file transaction or protection from hostile filesystem races.

Quint documents LMT for multiple output files and ordered fragments. LMT also supports redefinitions and macro expansion. Entangled provides Markdown tangling and source stitch-back, and Org Babel requires an Org source workflow. For this skill the PowerShell subset borrows LMT-style fence operators and keeps overwrite checks, path restrictions, and byte verification in one entry point. The first fragment uses `=` and later fragments use `+=`. [Quint literate guide](https://quint.sh/docs/literate) · [LMT](https://github.com/driusan/lmt) · [Entangled manual](https://entangled.github.io/manual/) · [Org tangling](https://orgmode.org/manual/Extracting-Source-Code.html)
