# Building Translatable Database Systems

This guide walks through the design choices and step-by-step setup involved in adding multilingual content to an `Ecto`-backed application using `Localize.Translate`. By the end you will have a working schema where every translatable record carries its own translations in a single JSONB column, queryable from SQL with locale fallback, and editable through ordinary Phoenix forms.

## Why embedded translations?

The traditional pattern for multilingual content uses a side table per translatable schema:

```text
articles                    articles_translations
 id  title  body             id  article_id  locale  title  body
```

Every read joins both tables, every write touches both, and every new translatable schema doubles the number of tables, foreign keys, and migrations to keep in sync. The translation table is also semantically empty — it exists only because the database doesn't know how to store a dictionary in a column.

Modern PostgreSQL handles JSONB natively, so an alternative is to keep the translations on the original row:

```text
articles
 id  title           body            translations
                                     {"es": {"title": "...", "body": "..."},
                                      "fr": {"title": "...", "body": "..."}}
```

The base columns hold the canonical (default-locale) values; the JSONB column holds everything else. No joins, no separate migrations, no extra indexes for translation lookups. The shape is also self-describing — translations travel with the row.

`Localize.Translate` gives this pattern a name and a small library: a `use` macro that declares which fields are translatable, helpers for reading translated values with fallback, and `Ecto.Query` macros that compile down to SQL with the right `COALESCE` / JSONB-path logic.

## When this pattern fits and when it doesn't

**It fits when:**

* Translations are *editorial* — a small team curates the content for each locale.

* Records are mostly fetched whole. The application typically reads the article, then renders it.

* You want translations to version, soft-delete, and replicate alongside the parent row.

* You want a small number of related schemas — not a translation-driven CMS with hundreds of tables.

**It doesn't fit when:**

* Translations are *crowdsourced* and version-controlled independently. A side table with audit history is more honest.

* You need to query *across* translations: "find every article that mentions X in any locale". Possible with JSONB but cumbersome; a search index is usually a better answer.

* Translations are extremely large — a multi-MB localised body per locale will inflate the row and the table's TOAST overhead.

If the fit is partial, you can mix the two: small fields (title, slug, summary) embedded; long-form body in a side table.

## Step 1 — Decide on locales and a default

Before writing any code, pin down two things:

1. **Which locales will you support?** A fixed list of atoms: `[:en, :es, :fr, :"pt-BR"]`. Locale tags follow [BCP 47](https://www.rfc-editor.org/rfc/bcp/bcp47.txt) — language, optional script, optional region.

2. **Which locale is the default?** The default locale's content lives in the *base columns* of the table, not the JSON. This is significant: the default is the canonical value, the fallback target, and the row's identity in most situations.

A common choice is `:en` as the default. If your team works in another language, pick that — the default-locale content is what writers will edit most often, so it should match their working language.

## Step 2 — Database setup

Each translatable table needs one extra column — `:map` in Ecto, which becomes `jsonb` on PostgreSQL.

```elixir
defmodule MyApp.Repo.Migrations.AddTranslationsToArticles do
  use Ecto.Migration

  def change do
    alter table(:articles) do
      add :translations, :map
    end
  end
end
```

If you're starting from a new table, add the column inline:

```elixir
def change do
  create table(:articles) do
    add :title, :string
    add :body, :text
    add :translations, :map
    timestamps()
  end
end
```

No database function is needed: queries walk the locale chain in plain SQL (see Step 6). Releases before 0.4.0 needed a `translate_field` function created by `mix localize.translate.gen.translate_function`, which is now deprecated; [Migrating to 0.4](migrating_to_0_4.html) shows how to drop it.

Run the migration:

```bash
mix ecto.migrate
```

## Step 3 — Declare the schema

```elixir
defmodule MyApp.Article do
  use Ecto.Schema

  use Localize.Translate,
    translates: [:title, :body],
    locales: [:en, :es, :fr],
    default_locale: :en

  import Ecto.Changeset

  schema "articles" do
    field :title, :string
    field :body, :string
    translations :translations
    timestamps()
  end

  def changeset(article, params \\ %{}) do
    article
    |> cast(params, [:title, :body])
    |> cast_embed(:translations, with: &translations_changeset/2)
    |> validate_required([:title, :body])
  end

  defp translations_changeset(translations, params) do
    translations
    |> cast(params, [])
    |> cast_embed(:es)
    |> cast_embed(:fr)
  end
end
```

Three pieces of magic are happening here:

* **`use Localize.Translate`** records the translatable-field list, the locale list, and the default locale on the module. It also installs `__trans__/1` for runtime reflection and two `@after_compile` callbacks that validate the configuration against the actual struct.

* **`translations :translations`** expands at compile time into an `embeds_one :translations, Translations, …` plus two generated submodules: `MyApp.Article.Translations` (the locale-keyed container) and `MyApp.Article.Translations.Fields` (the shape of each per-locale embed). The default locale is *deliberately omitted* from the container — its values live in the base columns. To use a per-locale schema of your own in place of the generated `Fields`, see "A per-locale schema of your own" under Step 8.

* **`cast_embed(:translations, with: &translations_changeset/2)`** lets you control which locales accept input. Listing `:es` and `:fr` here is what enables those locales to be set through the form. You can omit a locale here to make it read-only, or `validate_required` inside the per-locale changeset.

After compilation, `MyApp.Article` exposes:

```elixir
iex> MyApp.Article.__trans__(:fields)
[:title, :body]

iex> MyApp.Article.__trans__(:locales)
[:en, :es, :fr]

iex> MyApp.Article.__trans__(:default_locale)
:en

iex> MyApp.Article.__trans__(:container)
:translations

iex> MyApp.Article.__trans__(:associations)
[:translations]
```

These are used internally by `translate/2,3` and `QueryBuilder`, but they're public — feel free to drive UI off them (e.g. iterate the locale list to render input fields).

## Step 4 — Insert and update translated content

Translations are ordinary Ecto changesets all the way down. A controller action might look like:

```elixir
def update(conn, %{"id" => id, "article" => params}) do
  changeset = Article.changeset(Articles.get!(id), params)

  case Repo.update(changeset) do
    {:ok, article} -> ...
    {:error, changeset} -> ...
  end
end
```

The `params` shape mirrors the schema. The rest of this guide reads and queries the article these params create:

```elixir
iex> alias MyApp.{Article, Repo}
iex> params = %{
...>   "title" => "How to write a spell-checker",
...>   "body" => "Suppose we want to ...",
...>   "translations" => %{
...>     "es" => %{"title" => "Cómo escribir un corrector ortográfico", "body" => "..."},
...>     "fr" => %{"title" => "Comment écrire un correcteur orthographique", "body" => "..."}
...>   }
...> }
iex> changeset = Article.changeset(struct!(Article), params)
iex> changeset.valid?
true
iex> article = Repo.insert!(changeset)
iex> article.translations.es.title
"Cómo escribir un corrector ortográfico"
```

For Phoenix forms, `<.inputs_for field={@form[:translations]}>` followed by another `<.inputs_for>` for each locale gives you the right nesting. Writing a per-locale partial keeps the template tidy.

## Step 5 — Read translations at runtime

`Localize.Translate.translate/2,3` is the read side. It looks up a value in the JSON for the requested locale, falls back to the base column if the locale has no entry, and accepts an explicit fallback chain when you want graceful degradation.

```elixir
iex> import Localize.Translate, only: [translate: 1, translate: 2, translate: 3, translate!: 3]

iex> translate(article, :title, :fr)
"Comment écrire un correcteur orthographique"

iex> translate(article, :title, :de)
"How to write a spell-checker"

iex> translate(article, :title, [:de, :es, :en])
"Cómo escribir un corrector ortográfico"

iex> translate(article, :fr).title
"Comment écrire un correcteur orthographique"

iex> translate!(article, :title, :de)
** (RuntimeError) translation doesn't exist for field ':title' in locale :de
```

In order: a single field; a missing locale falling back to the base column; an explicit fallback chain, tried in order; the whole struct, with its fields replaced; and the strict variant, which raises instead of falling back.

`translate/2` (whole struct) is recursive: it traverses the fields `__trans__(:associations)` names (an Ecto schema's associations and embeds), translating every child that is itself translatable. Anything else is left alone, including unloaded associations (`%Ecto.Association.NotLoaded{}`), so it's safe to call before `Repo.preload/2`.

### Where does the "current locale" come from?

The current locale is Localize's: `Localize.get_locale/0`, set for the calling process with `Localize.put_locale/1`. In a Phoenix application a plug usually sets it from the request, such as `Localize.Plug.PutLocale` from `localize_web`, which reads the URL, the session or `Accept-Language`.

`translate/1`, and `translate/2` given a field name, read it and walk its CLDR parent chain:

```elixir
iex> Localize.put_locale(:fr)

iex> translate(article).title
"Comment écrire un correcteur orthographique"

iex> translate(article, :title)
"Comment écrire un correcteur orthographique"
```

Every other read takes an explicit locale, so code that resolves the locale some other way, from a user preference say, passes it in: `translate(article, :title, user.locale)`.

## Step 6 — Query translated content

`Localize.Translate.QueryBuilder.translated/4` builds an `Ecto.Query` fragment that returns the right value for the row, locale, and fallback chain — entirely in SQL. It handles three cases distinctly:

Whether the locale is a literal, a `Localize.LanguageTag` or any other runtime value, the query is built the same way. The locale is expanded through the CLDR parent chain, validated and filtered to the schema's `:locales` when the query runs, and the resulting array is passed as one parameter. Its first four locales are read with plain expressions, so the query costs about the same as a hand-written `jsonb` expression; a CLDR chain from a single locale is at most three long. A longer chain, such as one built from an `Accept-Language` list, walks the rest with a subquery. The row's columns are read through Ecto, so any binding name, join or subquery works, and no database function is involved.

**A field:**

Beside the article from Step 4, save a second one with only a base title:

```elixir
iex> import Localize.Translate.QueryBuilder
iex> import Ecto.Query
iex> Repo.insert!(struct!(Article, title: "Elixir"))
iex> query =
...>   from a in Article,
...>     where: translated(Article, a.title, :fr) == "Elixir",
...>     select: a.title
iex> Repo.all(query)
["Elixir"]
```

Compiles to (parameters shown inline):

```sql
WHERE COALESCE(
  CASE WHEN chain[1] = 'en' THEN a0."title" ELSE a0."translations"->chain[1]->>'title' END,
  CASE WHEN chain[2] = 'en' THEN a0."title" ELSE a0."translations"->chain[2]->>'title' END,
  CASE WHEN chain[3] = 'en' THEN a0."title" ELSE a0."translations"->chain[3]->>'title' END,
  CASE WHEN chain[4] = 'en' THEN a0."title" ELSE a0."translations"->chain[4]->>'title' END,
  CASE WHEN cardinality(chain) > 4 THEN (... the rest of the chain ...) END,
  a0."title"
) = 'Elixir'
```

Here `chain` stands for the array parameter, `ARRAY['fr']`, and `'en'` is the default locale. A locale's value is its translation, or the base column for the default locale, and `COALESCE` takes the first that is not null; a position past the end of the chain is null and reads nothing. The base column is the final fallback, so articles with no French translation are still matched if their default `title` happens to equal "Elixir". This is the same rule `translate/3` applies in memory.

**The whole record (presence check):**

```elixir
iex> query =
...>   from a in Article,
...>     where: not is_nil(translated(Article, a, :es)),
...>     select: a.title
iex> Repo.all(query)
["How to write a spell-checker"]
```

This is the first locale in the chain whose translations are present, or `NULL`. A structured translation stores a missing locale as JSON `null`, which counts as absent, so plain `is_nil/1` works whether the JSONB was `{}` or `{"es": null}`.

**A fallback chain, literal or at runtime:**

```elixir
iex> needle = "Cómo escribir un corrector ortográfico"
iex> query =
...>   from a in Article,
...>     where: translated(Article, a.title, [:de, :es]) == ^needle,
...>     select: a.title
iex> Repo.all(query)
["How to write a spell-checker"]
iex> locale = Localize.LanguageTag.new!("es-MX")
iex> query =
...>   from a in Article,
...>     where: translated(Article, a.title, locale) == ^needle,
...>     select: a.title
iex> Repo.all(query)
["How to write a spell-checker"]
```

Both produce the SQL above with a longer locale array: `:de` is not one of the schema's locales and is left out, and `es-MX` walks `es-419` to `es`. A locale that is not valid, `nil` included, is left out of the array, so a locale taken from a request never raises.

### A default locale known only at runtime

A multi-site application often writes each site's base columns in that site's own language. Give `:default_locale` a function instead of a locale:

```elixir
use Localize.Translate,
  translates: [:title, :body],
  locales: [:en, :es, :fr],
  default_locale: {MyApp.Sites, :default_locale, []}
```

`translate/2,3` call it with the struct, as `MyApp.Sites.default_locale(article)`, so each record can answer for its own site. A query has no record, so it calls the function with `nil`; pass the site's language to the query instead:

```elixir
iex> site = %{locale: "es"}
iex> query =
...>   from a in Article,
...>     where: a.title == "How to write a spell-checker",
...>     select: translated(Article, a.title, :es, default_locale: site.locale)
iex> Repo.all(query)
["How to write a spell-checker"]
```

With `default_locale: site.locale` the base columns are taken to be Spanish, so a Spanish read returns the base title; without the option the schema's `:en` default applies and the same query returns the Spanish translation, `"Cómo escribir un corrector ortográfico"`.

When no default resolves, every locale is looked up in the translation container and the base column is only the final fallback. That is correct as long as the container never holds an entry for the locale the base columns are written in, so keep that text in the base columns. With a function default, `translations/1` generates an embed for every locale in `:locales`, because it cannot know the default at compile time, so end the changeset with `Localize.Translate.validate_translations/1`, which refuses text in the record's own default locale:

```elixir
def changeset(article, params) do
  article
  |> cast(params, [:title, :body, :site_id])
  |> cast_embed(:translations)
  |> Localize.Translate.validate_translations()
end
```

Changing a site's default language later leaves its base columns in the old language. Moving the text between the base columns and the container is a migration for your application to write.

### `translated_as/4` for SELECT clauses

When you want the translated value to come back loaded into a struct, alias it to the base column name:

```elixir
iex> query =
...>   from a in Article,
...>     order_by: a.id,
...>     select: %{a | title: translated_as(Article, a.title, :fr)}
iex> query
...> |> Repo.all()
...> |> Enum.map(& &1.title)
["Comment écrire un correcteur orthographique", "Elixir"]
```

The `_as` wrapper turns the fragment into `... AS "title"`, which Ecto then loads into each `Article`'s `title` field without further conversion. Useful for listing pages where the rest of the row stays in the database default.

## Step 7 — Choosing what to translate

A few patterns to keep in mind as the schema grows.

**Translate only what's actually multilingual.** Slugs, timestamps, ids, foreign keys, and other structural columns belong in the base schema. Treat `:translates` as a deliberate list, not a dump.

**Keep fields short.** The JSONB column is fetched in its entirety on every read of the row. A 5-locale article with three 500-byte fields adds ~7.5KB to the row — fine. A 5-locale article with 5MB of HTML per locale, not fine. For long-form body content, consider a `body_translations` *table* keyed by `(article_id, locale)` and continue to embed everything else.

**Be deliberate about whether `nil` means missing or empty.** A `nil` translation counts as missing everywhere: `translate/3` and `QueryBuilder.translated/4` move on to the next locale in the chain and end at the base value, and `translate!/3` raises. If you need to distinguish "no Spanish translation yet" from "deliberately empty in Spanish," store an empty string, which is a value and ends the chain, or keep a separate "translated locales" set.

**Index translations only when you have to.** A `CREATE INDEX articles_es_title_idx ON articles ((translations->'es'->>'title'))` is a perfectly good way to make per-locale searches fast, but each index is per-locale — adding a locale means another migration. Trigram indexes (`pg_trgm`) over the same expression handle ILIKE-style queries efficiently.

## Step 8 — Custom translation containers

If `:translations` collides with an existing field, or if a schema stores translations as a free-form map (e.g. machine-translated keys, no embedded schema), set `:container`:

```elixir
defmodule MyApp.Comment do
  use Ecto.Schema

  use Localize.Translate,
    translates: [:comment],
    container: :transcriptions,
    locales: [:en, :es, :fr],
    default_locale: :en

  schema "comments" do
    field :comment, :string
    field :transcriptions, :map
  end
end
```

With a `:map` field instead of `embeds_one`, you skip the structured-schema generation entirely. The trade-off is that you give up changeset-driven validation per locale — the map accepts anything. This works well when translations come from a pipeline (a translation service, an import job) rather than a form.

`Localize.Translate.translate/3` and `Localize.Translate.QueryBuilder.translated/4` work identically on both shapes — the only difference is what your changesets enforce.

### A per-locale schema of your own

Between the generated `Fields` schema and a free-form map sits a third shape: the generated `Translations` container, with each locale embedding a schema you write. Use it to keep state beside each locale's translations — who translated it, when, whether a person has reviewed it — and to give each locale a changeset of your own.

```elixir
defmodule MyApp.Article.TranslationFields do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key false
  embedded_schema do
    field :title, :string
    field :body, :string
    field :translated_by, :string
    field :translated_at, :utc_datetime
  end

  def changeset(fields, params) do
    fields
    |> cast(params, [:title, :body, :translated_by, :translated_at])
    |> validate_required([:title])
  end
end
```

Name it in the `translations` call of the parent schema:

```elixir
translations :translations, Translations, fields_module: MyApp.Article.TranslationFields
```

The schema must define every field in `:translates` as a `:string`, and must be compiled before the parent, so define it in a module of its own, not nested in the parent; both are checked when the parent compiles. `translate/2,3` and the query macros read only the translatable fields, so the extra fields never leak into a translated record; read them from the embed itself, `article.translations.es.translated_by`. `Localize.Translate.JSON` writes a date, a time and a `Decimal` in such a schema as text.

To write both the `Translations` and the per-locale schema by hand, pass `build_field_schema: false` instead; the two options cannot be combined.

## Step 9 — Forms and Phoenix LiveView

A reusable form partial that walks the locale list:

```heex
<.simple_form for={@form} phx-submit="save">
  <.input field={@form[:title]} label="Title (English)" />
  <.input field={@form[:body]} type="textarea" label="Body (English)" />

  <.inputs_for :let={translations_form} field={@form[:translations]}>
    <%= for locale <- MyApp.Article.__trans__(:locales) -- [:en] do %>
      <.inputs_for :let={fields_form} field={translations_form[locale]}>
        <h3>{Phoenix.Naming.humanize(locale)}</h3>
        <.input field={fields_form[:title]} label="Title" />
        <.input field={fields_form[:body]} type="textarea" label="Body" />
      </.inputs_for>
    <% end %>
  </.inputs_for>

  <:actions>
    <.button>Save</.button>
  </:actions>
</.simple_form>
```

Driving the locale list off `__trans__(:locales)` means adding a locale is *only* a schema change — the form picks it up automatically. The `:translates` list is `[:title, :body]` here, but the same partial works for any number of translatable fields by walking `__trans__(:fields)`.

## Step 10 — Testing

Three properties are worth dedicated tests:

**Fallback behaviour.** Insert a record with no translations for the locale-under-test, request it, and assert you got the base value:

```elixir
test "missing locale falls back to base value" do
  article = insert!(struct!(Article, title: "Hello"))
  assert Localize.Translate.translate(article, :title, :de) == "Hello"
end
```

**Query fallback chain returns the right row count.** This catches `NULLIF` and `COALESCE` regressions, which are easy to break with adjacent changes:

```elixir
test "fallback chain finds the first available locale" do
  spanish = struct!(Article.Translations.Fields, title: "Hola")
  insert!(struct!(Article, translations: struct!(Article.Translations, es: spanish)))
  insert!(struct!(Article))

  query = from a in Article, where: not is_nil(translated(Article, a, [:de, :es]))
  assert Repo.aggregate(query, :count) == 1
end
```

**Round-trip through JSONB.** Insert, fetch, and assert the embedded struct survives the SQL/JSON encoding:

```elixir
test "embedded translations round-trip" do
  spanish = struct!(Article.Translations.Fields, title: "Hola", body: "Mundo")
  article = insert!(struct!(Article, translations: struct!(Article.Translations, es: spanish)))

  reloaded = Repo.get!(Article, article.id)
  assert reloaded.translations.es.title == "Hola"
end
```

These three tests give high coverage of the moving parts. The `Localize.Translate` test suite has fuller examples — see `test/localize/translate/query_builder_test.exs` for query-side scenarios and `test/localize/translator_test.exs` for read-side.

## Operational considerations

**Migrations across locales.** Adding a locale doesn't need a database migration — only a schema change. Adding a translatable field *does* require code-level changes (and possibly a backfill if the column was previously empty), but the database still doesn't change.

**Removing a locale.** Stop listing it in `:locales`, then optionally backfill: `UPDATE articles SET translations = translations - 'de'` strips that key from every row.

**Renaming a translatable field.** This is the awkward case — the field name is embedded in the JSON keys of every locale. A renaming migration runs one statement per locale; for `es`:

```sql
UPDATE articles
SET translations = jsonb_set(
  translations #- '{es,old_name}',
  '{es,new_name}',
  translations->'es'->'old_name'
)
WHERE translations->'es' ? 'old_name';
```

It's not difficult, but it's not free. Worth planning for at design time — favour stable field names.

**Storage.** JSONB has overhead per key. For a 4-locale, 3-field article: ~1KB minimum per row before content. PostgreSQL TOAST-compresses long values, so realistic article translations live somewhere in the 5–20KB range per row. Index and query plans behave normally up to this size.

**Backup and replication.** No special handling needed. JSONB columns round-trip through `pg_dump` and logical replication unchanged.

## Step 11 — Working with `LanguageTag` and parent fallbacks

`Localize.Translate` builds on [`:localize`](https://hex.pm/packages/localize) for locale handling, so a few things come for free without any extra setup.

**Locales validate.** Every locale you pass — in `:locales`, in `translate/N`, in `locale_chain/2` and its `:supported` option, in `QueryBuilder.translated/4` — is resolved by `Localize.LanguageTag.new/1` to its `resolved_locale_id`, the CLDR locale itself whatever locales Localize is configured for, and its parents come from `Localize.Locale.fallback_chain/2`. Atoms, strings, and `%Localize.LanguageTag{}` structs converge to the same `resolved_locale_id` atom, and locales are compared by that atom; a tag from `Localize.validate_locale/1` gives its `resolved_locale_id`, never the configured locale it matched. At runtime `translate/2,3` and `QueryBuilder.translated/4` leave an invalid locale out of the fallback chain rather than raise on it, so a locale taken from a request is safe to pass; `locale_chain/2` returns it as an error, and only `translate!/3` raises it.

```elixir
defmodule MyApp.RegionalArticle do
  use Ecto.Schema

  use Localize.Translate,
    translates: [:title, :body],
    locales: [:en, "en-AU", Localize.LanguageTag.new!("en-AU"), :es, :fr],
    default_locale: :en

  schema "articles" do
    field :title, :string
    field :body, :string
    translations :translations
  end
end
```

After validation and dedup, the bare atom, the string, and the `LanguageTag` for the same locale collapse to one entry:

```elixir
iex> MyApp.RegionalArticle.__trans__(:locales)
[:en, :"en-AU", :es, :fr]
```

A locale that does not resolve is refused:

```elixir
iex> Localize.Translate.locale_id(:englsh)
{:error, %Localize.InvalidLocaleError{locale_id: "englsh"}}
```

So typos raise at compile time:

```elixir
use Localize.Translate,
  translates: [:title],
  locales: [:en, :englsh],  # ** (Localize.InvalidLocaleError) The locale "englsh" is not valid.
  default_locale: :en
```

**Fallbacks walk parents.** Any locale you pass to `translate/N` expands into a CLDR parent chain:

```elixir
iex> tag = Localize.LanguageTag.new!("en-AU")
iex> Localize.Translate.locale_chain(tag)
{:ok, [:"en-AU", :"en-001", :en]}
iex> Localize.Translate.translate(article, :title, tag)
"How to write a spell-checker"
iex> Localize.Translate.translate(article, :title, :"es-MX")
"Cómo escribir un corrector ortográfico"
```

The `en-AU` read tries `:"en-AU"`, then `:"en-001"`, then `:en`, and ends at the base column. This avoids needing to store an `en-AU` translation explicitly — the user's preferred regional locale degrades gracefully to the language-level one. The same walk happens for atom locales: `:"es-MX"` tries `:"es-MX"` → `:"es-419"` → `:es`.

**`translate/1` and `translate/2` (with a field name) default to `Localize.get_locale/0`.** Here the current locale `fr-CA` walks to `fr`:

```elixir
iex> Localize.with_locale("fr-CA", fn -> Localize.Translate.translate(article, :title) end)
"Comment écrire un correcteur orthographique"
```

**`QueryBuilder` does the same walk in SQL, filtered to supported locales.**

```elixir
iex> tag = Localize.LanguageTag.new!("es-419")
iex> Localize.Translate.locale_chain(tag, supported: Article.__trans__(:locales), default_locale: :en)
{:ok, [:es]}
iex> query =
...>   from a in Article,
...>     where: translated(Article, a.title, tag) == ^needle,
...>     select: a.title
iex> Repo.all(query)
["How to write a spell-checker"]
```

When the query is built, the tag is expanded to `[:"es-419", :es]`, filtered against the schema's declared `[:en, :es, :fr]`, and only `:es` reaches SQL, which keeps the locale array passed to the database minimal. The default locale is always kept, listed or not, and `translate/2,3` filter the chain the same way, so a read in memory and a query agree. A literal `:"es-419"` is expanded the same way.

### Trade-off

Validation catches typos in `:locales` at compile time, but locks you out of free-form locale keys. If you want to key translations by something other than a CLDR locale identifier (e.g. `:legalese_en`), `Localize.Translate` is the wrong tool — store the data in a plain JSONB column instead.

## Where to next

* For Ash resources, the `AshLocalize.Translations` extension being contributed to [`ash_localize`](https://github.com/team-alembic/ash_localize) keeps translations in the same column shape, adds `translated_<field>` calculations that filter and sort in SQL, and validates writes against each tenant's languages.

* The `Localize.Translate` moduledoc describes the `use` macro options in full.

* `Localize.Translate.translate/2`, `translate/3`, and `translate!/3` document the read-side functions and their fallback semantics.

* `Localize.Translate.QueryBuilder` documents the query macros and the SQL they emit.

* `Localize.Translate.JSON` covers the `:json`-based adapter Ecto and Postgrex are configured to use — relevant if you want to swap in a different JSON library.

For the rest of the localisation stack — number formatting, dates, plurals, list formatting — pair `Localize.Translate` with [`localize`](https://hex.pm/packages/localize) and the rest of its family of libraries.
