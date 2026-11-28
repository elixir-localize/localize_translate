defmodule Localize.Translate.QueryBuilderTest do
  use Localize.Translate.TestCase

  import Localize.Translate.QueryBuilder

  alias Localize.Translate.{Article, Book, Comment}

  setup do
    [
      translated_article: insert(:article),
      untranslated_article: insert(:article, translations: %{})
    ]
  end

  test "should find only one article translated to ES" do
    # Articles use nested structs for translations, this means that the translation container
    # always has the locale keys, but they are "null" if empty.
    count =
      Repo.one(
        from(
          a in Article,
          where: not is_nil(translated(Article, a, :es)),
          select: count(a.id)
        )
      )

    assert count == 1
  end

  test "should not find any article translated to DE" do
    count =
      Repo.one(
        from(
          a in Article,
          where: not is_nil(translated(Article, a, :de)),
          select: count(a.id)
        )
      )

    assert count == 0
  end

  test "should find one article translated to ES falling back from DE" do
    query =
      from(
        a in Article,
        where: not is_nil(translated(Article, a, [:de, :es])),
        select: count(a.id)
      )

    count = Repo.one(query)

    assert count == 1
  end

  test "should find no article translated to DE falling back from RU since neither exist" do
    query =
      from(
        a in Article,
        where: not is_nil(translated(Article, a, [:ru, :de])),
        select: count(a.id)
      )

    count = Repo.one(query)

    assert count == 0
  end

  # This is an example where we use `NULLIF(value, 'null')` to
  # standardise on using SQL NULL in all cases where there is no data.
  test "that a valid locale that has no translations returns nil (not 'null')" do
    query =
      from(
        a in Book,
        where: is_nil(translated(Book, a, :it)),
        select: count(a.id)
      )

    count = Repo.one(query)

    assert count == 2
  end

  test "that a valid locale that has no translations returns nil for locale chain" do
    count =
      Repo.one(
        from(
          a in Book,
          where: is_nil(translated(Book, a, [:de, :it])),
          select: count(translated(Book, a, [:de, :it]))
        )
      )

    # Both rows return NULL and count(column) doesn't include
    # rows where is_null(column)
    assert count == 0
  end

  test "that a valid locale that has no translations returns nil for dynamic locales" do
    count =
      Repo.one(
        from(
          a in Book,
          where: is_nil(translated(Book, a, Localize.Translate.Factory.locales(:it))),
          select: count(a.id)
        )
      )

    assert count == 2
  end

  test "should find all books falling back from DE since EN is default" do
    count =
      Repo.one(
        from(
          a in Book,
          where: not is_nil(translated(Book, a.title, [:de, :en])),
          select: count(a.id)
        )
      )

    assert count == 2
  end

  test "should find all books with dynamic fallback chain" do
    count =
      Repo.one(
        from(
          a in Book,
          where:
            not is_nil(translated(Book, a.title, Localize.Translate.Factory.locales([:it, :es]))),
          select: count(a.id)
        )
      )

    assert count == 2
  end

  test "should select all books with dynamic fallback chain" do
    result =
      Repo.all(
        from(
          a in Book,
          select: translated_as(Book, a.title, Localize.Translate.Factory.locales([:it, :es])),
          where:
            not is_nil(translated(Book, a.title, Localize.Translate.Factory.locales([:it, :es])))
        )
      )

    assert length(result) == 2
  end

  test "should find all books falling back from DE since EN is default (using is_nil)" do
    count =
      Repo.one(
        from(
          a in Book,
          where: not is_nil(translated(Book, a.title, [:de, :en])),
          select: count(a.id)
        )
      )

    assert count == 2
  end

  test "select the translated (or base) column falling back from unknown DE to default EN",
       %{translated_article: translated_article, untranslated_article: untranslated_article} do
    result =
      Repo.all(
        from(
          a in Book,
          select: translated_as(Book, a.title, [:de, :en]),
          where: not is_nil(translated(Book, a.title, [:de, :en]))
        )
      )

    assert length(result) == 2
    assert [translated_article.title, untranslated_article.title]
  end

  test "model with partial translations inserts" do
    brochure = insert(:brochure)
    assert %Localize.Translate.Brochure{} = brochure
    assert %Localize.Translate.Brochure.Translations{} = brochure.translations
    assert %Localize.Translate.Brochure.Translations.Fields{} = brochure.translations.ja
  end

  test "that the translated column is a simple string",
       %{translated_article: translated_article, untranslated_article: untranslated_article} do
    [first, second] =
      Repo.all(
        from(
          a in Book,
          select: translated(Book, a.title, :en)
        )
      )

    assert first == translated_article.title
    assert second == untranslated_article.title
  end

  test "select translations for a valid locale with no data should return the default",
       %{translated_article: translated_article, untranslated_article: untranslated_article} do
    result =
      Repo.all(
        from(
          a in Book,
          select: translated_as(Book, a.title, :it)
        )
      )

    assert result == [translated_article.title, untranslated_article.title]
  end

  test "select translations for a valid locale with no data should fallback to the default" do
    results =
      Repo.all(
        from(
          a in Book,
          select: translated_as(Book, a.title, [:it, :en])
        )
      )

    for result <- results do
      assert result =~ "Article title in English"
    end
  end

  test "should use a custom translation container automatically",
       %{translated_article: article} do
    with comment <- hd(article.comments) do
      matches =
        Repo.all(
          from(
            c in Comment,
            where: translated(Comment, c.comment, :fr) == ^comment.transcriptions["fr"]["comment"]
          )
        )

      assert Enum.count(matches) == 1
      assert hd(matches).id == comment.id
    end
  end

  test "should find an article by its FR title",
       %{translated_article: article} do
    matches =
      Repo.all(
        from(
          a in Article,
          where: translated(Article, a.title, :fr) == ^article.translations.fr.title
        )
      )

    assert Enum.count(matches) == 1
    assert hd(matches).id == article.id
  end

  test "should not find an article by a non existent translation" do
    count =
      Repo.one(
        from(
          a in Article,
          select: count(a.id),
          where: translated(Article, a.title, :es) == "FAKE TITLE"
        )
      )

    assert count == 0
  end

  test "should find an article by partial and case insensitive translation",
       %{translated_article: article} do
    first_words =
      article.translations.es.body
      |> String.split()
      |> Enum.take(3)
      |> Enum.join(" ")
      |> Kernel.<>("%")

    matches =
      Repo.all(
        from(
          a in Article,
          where: ilike(translated(Article, a.body, :es), ^first_words)
        )
      )

    assert Enum.count(matches) == 2
    assert hd(matches).id == article.id
  end

  test "should not find an article by incorrect case using case sensitive translation",
       %{translated_article: article} do
    first_words =
      article.translations.fr.body
      |> String.split()
      |> Enum.take(3)
      |> Enum.join(" ")
      |> String.upcase()
      |> Kernel.<>("%")

    count =
      Repo.one(
        from(
          a in Article,
          select: count(a.id),
          where: like(translated(Article, a.body, :fr), ^first_words)
        )
      )

    assert count == 0
  end

  test "should find an article by incorrect case using case insensitive translation",
       %{translated_article: article} do
    first_words =
      article.translations.fr.body
      |> String.split()
      |> Enum.take(3)
      |> Enum.join(" ")
      |> String.upcase()
      |> Kernel.<>("%")

    query =
      from(
        a in Article,
        where: ilike(translated(Article, a.body, :fr), ^first_words)
      )

    matches = Repo.all(query)

    assert Enum.count(matches) == 2
    assert hd(matches).id == article.id
  end

  test "should find an article looking for one of its comments translations",
       %{translated_article: article} do
    with comment <- hd(article.comments).transcriptions["es"]["comment"] do
      matches =
        Repo.all(
          from(
            a in Article,
            join: c in Comment,
            on: a.id == c.article_id,
            where: translated(Comment, c.comment, :es) == ^comment
          )
        )

      assert Enum.count(matches) == 1
      assert hd(matches).id == article.id
    end
  end

  test "should find an article looking for a translation and one of its comments translations",
       %{translated_article: article} do
    with title <- article.translations.fr.title,
         comment <- hd(article.comments).transcriptions["fr"]["comment"] do
      matches =
        Repo.all(
          from(
            a in Article,
            join: c in Comment,
            on: a.id == c.article_id,
            where: translated(Article, a.title, :fr) == ^title,
            where: translated(Comment, c.comment, :fr) == ^comment
          )
        )

      assert Enum.count(matches) == 1
      assert hd(matches).id == article.id
    end
  end

  test "should raise when adding conditions to an untranslatable field" do
    # Since the QueryBuilder errors are emitted during compilation, we do a
    # little trick to delay the compilation of the query until the test
    # is running, so we can catch the raised error.
    invalid_module =
      quote do
        defmodule TestWrongQuery do
          require Ecto.Query
          import Ecto.Query, only: [from: 2]

          def invalid_query do
            from(
              a in Article,
              where: not is_nil(translated(Article, a.translations, :es))
            )
          end
        end
      end

    assert_raise ArgumentError,
                 "'Localize.Translate.Article' module must declare 'translations' as translatable",
                 fn -> Code.eval_quoted(invalid_module) end
  end

  describe "a store that is not queryable" do
    # `Localize.Translate.Page` keeps its translations in `SiblingResource`, which fills
    # the container in Elixir after loading, so there is no column for SQL to read.
    @not_queryable "'Localize.Translate.Page' keeps its translations in " <>
                     "Localize.Translate.Store.SiblingResource, which cannot be queried in SQL"

    test "refuses a field query when it is compiled" do
      query =
        quote do
          defmodule SiblingFieldQuery do
            import Ecto.Query, only: [from: 2]
            import Localize.Translate.QueryBuilder

            def query do
              from(p in Localize.Translate.Page,
                where: translated(Localize.Translate.Page, p.title, :es) == "Título"
              )
            end
          end
        end

      error = assert_raise ArgumentError, fn -> Code.eval_quoted(query) end
      assert error.message =~ @not_queryable
    end

    test "refuses a whole-record query when it is compiled" do
      query =
        quote do
          defmodule SiblingRecordQuery do
            import Ecto.Query, only: [from: 2]
            import Localize.Translate.QueryBuilder

            def query do
              from(p in Localize.Translate.Page,
                where: not is_nil(translated(Localize.Translate.Page, p, :es))
              )
            end
          end
        end

      error = assert_raise ArgumentError, fn -> Code.eval_quoted(query) end
      assert error.message =~ @not_queryable
    end

    test "refuses translated_as/4 when it is compiled" do
      query =
        quote do
          defmodule SiblingSelectQuery do
            import Ecto.Query, only: [from: 2]
            import Localize.Translate.QueryBuilder

            def query do
              from(p in Localize.Translate.Page,
                select: %{p | title: translated_as(Localize.Translate.Page, p.title, :es)}
              )
            end
          end
        end

      error = assert_raise ArgumentError, fn -> Code.eval_quoted(query) end
      assert error.message =~ @not_queryable
    end
  end

  test "should allow passing the locale from a variable" do
    locale = :es

    articles =
      Repo.all(
        from(
          a in Article,
          order_by: translated(Article, a.title, locale)
        )
      )

    assert Enum.any?(articles)
  end

  test "should allow passing the locale from a function" do
    locale = fn -> :es end

    articles =
      Repo.all(
        from(
          a in Article,
          order_by: translated(Article, a.title, locale.())
        )
      )

    assert Enum.any?(articles)
  end

  describe "with any binding name, joins and literal locales" do
    test "a binding not named after the table works with literal and runtime locales" do
      book = insert(:book)
      id = book.id
      locale = :es

      literal =
        Repo.one(from(b in Book, where: b.id == ^id, select: translated(Book, b.title, :es)))

      runtime =
        Repo.one(from(b in Book, where: b.id == ^id, select: translated(Book, b.title, locale)))

      whole = Repo.one(from(b in Book, where: b.id == ^id, select: translated(Book, b, locale)))

      assert literal == book.translations.es.title
      assert runtime == book.translations.es.title
      assert whole["title"] == book.translations.es.title
    end

    test "a joined schema is translated alongside the first",
         %{translated_article: article} do
      id = article.id
      locale = :fr

      rows =
        Repo.all(
          from(c in Comment,
            join: a in Article,
            on: c.article_id == a.id,
            where: a.id == ^id,
            select: {translated(Comment, c.comment, locale), translated(Article, a.title, locale)}
          )
        )

      comments = Repo.all(from(c in Comment, where: c.article_id == ^id))

      assert length(rows) == 2

      for comment <- comments do
        assert {comment.transcriptions["fr"]["comment"], article.translations.fr.title} in rows
      end
    end

    test "a literal locale walks the CLDR parent chain", %{translated_article: article} do
      id = article.id

      title =
        Repo.one(
          from(a in Article, where: a.id == ^id, select: translated(Article, a.title, :"es-419"))
        )

      assert title == article.translations.es.title
    end

    test "a literal locale that is not valid falls back to the base column",
         %{translated_article: article} do
      id = article.id

      title =
        Repo.one(
          from(a in Article,
            where: a.id == ^id,
            select: translated(Article, a.title, ["not a locale", :fr])
          )
        )

      assert title == article.translations.fr.title
    end

    test "a nil field moves on to the next locale" do
      %{id: id} =
        Repo.insert!(
          struct!(Comment,
            comment: "English",
            transcriptions: %{"es" => %{"comment" => nil}, "fr" => %{"comment" => "French"}}
          )
        )

      locales = [:es, :fr]

      literal =
        Repo.one(
          from(c in Comment,
            where: c.id == ^id,
            select: translated(Comment, c.comment, [:es, :fr])
          )
        )

      runtime =
        Repo.one(
          from(c in Comment, where: c.id == ^id, select: translated(Comment, c.comment, locales))
        )

      assert literal == "French"
      assert runtime == "French"
    end

    test "a nil base value at the default locale moves on, as translate/3 does" do
      comment =
        Repo.insert!(
          struct!(Comment,
            comment: nil,
            transcriptions: %{"fr" => %{"comment" => "French"}}
          )
        )

      id = comment.id
      locales = [:en, :fr]

      literal =
        Repo.one(
          from(c in Comment,
            where: c.id == ^id,
            select: translated(Comment, c.comment, [:en, :fr])
          )
        )

      runtime =
        Repo.one(
          from(c in Comment, where: c.id == ^id, select: translated(Comment, c.comment, locales))
        )

      assert literal == "French"
      assert runtime == "French"
      assert Localize.Translate.translate(comment, :comment, locales) == "French"
    end

    test "a field with no value in any locale is nil" do
      %{id: id} = Repo.insert!(struct!(Comment, comment: nil, transcriptions: %{}))
      locales = [:en, :fr]

      assert Repo.one(
               from(c in Comment,
                 where: c.id == ^id,
                 select: translated(Comment, c.comment, locales)
               )
             ) == nil
    end
  end

  describe "with an invalid runtime locale" do
    test "a field falls back to the base column",
         %{translated_article: translated_article} do
      id = translated_article.id

      for locale <- ["not a locale", nil, ""] do
        rows =
          Repo.all(
            from(
              a in Article,
              select: translated(Article, a.title, locale),
              where: a.id == ^id
            )
          )

        assert rows == [translated_article.title], inspect(locale)
      end
    end

    test "an invalid locale in a chain is skipped",
         %{translated_article: translated_article} do
      id = translated_article.id
      locales = ["not a locale", :es]

      rows =
        Repo.all(
          from(
            a in Article,
            select: translated(Article, a.title, locales),
            where: a.id == ^id
          )
        )

      assert rows == [translated_article.translations.es.title]
    end

    test "a whole-locale query finds no translation",
         %{translated_article: translated_article} do
      id = translated_article.id
      locale = "not a locale"

      rows =
        Repo.all(
          from(
            a in Article,
            select: translated(Article, a, locale),
            where: a.id == ^id
          )
        )

      assert rows == [nil]
    end
  end

  describe "with LanguageTag and CLDR parent walking" do
    test "translated/3 accepts a LanguageTag and walks the CLDR parent chain",
         %{translated_article: translated_article} do
      # Article has `:es` translations; `:"es-419"` walks parents to `:es`.
      {:ok, tag} = Localize.LanguageTag.new("es-419")
      es_title = translated_article.translations.es.title

      [match] =
        Repo.all(
          from(
            a in Article,
            where: translated(Article, a.title, tag) == ^es_title
          )
        )

      assert match.id == translated_article.id
    end

    test "translated/3 with a LanguageTag filters the chain to the schema's supported locales",
         %{translated_article: translated_article} do
      # `:"en-AU"` walks to `:"en-001"` → `:en`. Article doesn't declare `:"en-AU"`
      # or `:"en-001"` so the chain reduces to `:en` (the default) and translated
      # returns the base column.
      {:ok, tag} = Localize.LanguageTag.new("en-AU")
      id = translated_article.id

      rows =
        Repo.all(
          from(
            a in Article,
            select: translated(Article, a.title, tag),
            where: a.id == ^id
          )
        )

      assert rows == [translated_article.title]
    end
  end
end
