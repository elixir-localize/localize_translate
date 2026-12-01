# TODO

Work planned for `localize_translate`; shipped changes are in the [CHANGELOG](CHANGELOG.md).

## Blocked

* [ ] **Lock localize 1.12 from hex and release 0.6.0** — `mix.exs` requires `{:localize, "~> 1.12"}` while `mix.lock` still holds 1.11.0; once 1.12 is on hex, run `mix deps.update localize`, let CI pass, and release 0.6.0. Blocked on localize ~> 1.12.

## Done

* [x] **Move to localize 1.12's `resolved_locale_id`** — `Locale.normalise/1` reads a tag's `resolved_locale_id`, never its `matched_locale_id`; the re-resolution from `canonical_locale_id` is gone, and the docs, guide and tests follow. Built against localize main through a path dependency. 2026-11-30, unreleased (0.6.0).

* [x] **No struct literals (rule 15)** — 135 test literals, three doctests and the guide examples build with `struct!/2`, and the negotiated-tag test takes its tag from `Localize.validate_locale/1` rather than updating a `LanguageTag`. 2026-11-29, unreleased (0.6.0).

* [x] **Store translations under CLDR locale ids only** — `put_translation/5` writes the CLDR id, `validate_translations/1` refuses other key forms, `SiblingResource` resolves row locales, and atom-keyed map containers are read. 2026-11-28, unreleased (0.6.0).

* [x] **Normalise every locale list a caller supplies** — `locale_chain/2` resolves `:supported` entries and returns a tagged tuple, refusing invalid entries, and `translations/4` resolves its locale list; item 31 of the Mishka gaps. 2026-11-28, unreleased (0.6.0).

* [x] **Call `Localize.Locale.fallback_chain/2`** — `Localize.Translate.Locale` takes its chains and storage keys from it, independent of the configured locales; its own parent walk is gone. 2026-11-28, unreleased (0.5.0, with localize 1.11).

* [x] **Store callbacks for 1.0** — `queryable?/1` takes the schema, `fetch_translation/4` may return `{:error, exception}`, and `QueryBuilder` refuses a store that is not queryable, as the `ash_localize` maintainers asked. 2026-11-26, v0.5.0.

* [x] **Ash integration** — built as `ash_localize_translate`, then merged into a fork of `ash_localize` as `AshLocalize.Translations`; design in [plans/ash-integration.md](plans/ash-integration.md). 2026-11-26.

* [x] **A function default locale and Ecto writes** — `validate_translations/1` keeps the default locale out of the container, for map containers and generated embeds, checking only when the container or the default changes. 2026-11-24, unreleased (0.4.0).

* [x] **Bring the Ash records up to date** — the plan's status, tasks and this list describe the built package; the README and guide point Ash users to `ash_localize_translate`. 2026-11-24.

* [x] **Own the `__trans__/1` reflection** — `reflection/1` generates every clause with defaults and checks its options at compile time; `use Localize.Translate` calls it. 2026-11-24, unreleased (0.4.0).

* [x] **A public locale id** — `locale_id/1`, so `ash_localize_translate` validates locales through the core rather than calling `Localize.validate_locale/1` itself; a language that resolves to `und` is refused and left out of chains. 2026-11-24, unreleased (0.4.0).

* [x] **Dialyzer on the 0.4.0 changes** — `Total errors: 0` on Elixir 1.20.5 / OTP 29.1.2. 2026-11-24.

* [x] **The `translate_field` generator task is deprecated** — it warns when run and its docs carry the deprecation; removal is for a later release. 2026-11-24, unreleased (0.4.0).

* [x] **House style** — 40 keyword-form functions in block form, 13 one-line pipelines split (doc examples and tests included), and `options` for `opts` in `using/1` and `__using__/1`. 2026-11-24, unreleased (0.4.0).

* [x] **Public docs follow the template** — `translations/3,4` gained `### Returns` (and `/4` its `### Options` and `### Examples`), `translate/1` a doctest, and `QueryBuilder.translated_as/4` examples. 2026-11-24, unreleased (0.4.0).

* [x] **`translate/1,2,3` never raise on bad input** — a field that is not translatable is its base value, a value that is not a struct passes through, and `translate!/3` raises an `ArgumentError`; `translate!/3` also loads sibling-store translations now. 2026-11-24, unreleased (0.4.0).

* [x] **The sibling-resource store validates instead of rescuing** — options and the subject's key are checked up front as tagged errors; only the repo call is rescued. 2026-11-24, unreleased (0.4.0).

* [x] **`translatable?/2` creates no atoms and never raises** — a string field is compared as a string, and a module that does not use `Localize.Translate` is `false`. 2026-11-24, unreleased (0.4.0).

* [x] **One rule for a `nil` translation** — it counts as missing in memory and in SQL, so a chain moves on to its next locale. 2026-11-24, unreleased (0.4.0).

* [x] **One function-free SQL shape for queries** — literal and runtime locales are expanded and validated the same way, and walked by a subquery that reads columns through Ecto; fixes the table-alias guess and literal locales skipping parent walking. 2026-11-24, unreleased (0.4.0).

* [x] **A caller-supplied per-locale schema** — `translations/3` takes `fields_module:` in place of the generated `Fields`, checked when the parent compiles; closes localize_translate#1. 2026-11-23, v0.3.0.
