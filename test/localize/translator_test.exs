defmodule Localize.TranslatorTest do
  use Localize.Translate.TestCase

  import Localize.Translate, only: [translate: 1, translate: 2, translate: 3, translate!: 3]

  describe "with embedded schema translations" do
    setup do
      # Only has translations for :es and :fr
      [article: build(:article)]
    end

    test "translate/3 returns the translation of a field",
         %{article: article} do
      assert translate(article, :body, :fr) == article.translations.fr.body
    end

    test "translate/3 falls back to the default value if the field is not translated",
         %{article: article} do
      assert translate(article, :body, :de) == article.body
    end

    test "translate!/3 fails if the field is not translated",
         %{article: article} do
      expected_error = "translation doesn't exist for field ':body' in locale :de"

      assert_raise RuntimeError, expected_error, fn ->
        translate!(article, :body, :de)
      end
    end

    test "translate/2 translates the whole struct",
         %{article: article} do
      fr_article = translate(article, :fr)

      assert fr_article.title == article.translations.fr.title
      assert fr_article.body == article.translations.fr.body

      for {fr_comment, index} <- Enum.with_index(fr_article.comments) do
        original_comment = Enum.at(fr_article.comments, index)
        assert fr_comment.comment == original_comment.transcriptions["fr"]["comment"]
      end
    end

    test "translate/2 falls back to the default locale if the translation does not exist",
         %{article: article} do
      de_article = translate(article, :de)

      assert de_article.title == article.title
      assert de_article.body == article.body

      for {de_comment, index} <- Enum.with_index(de_article.comments) do
        original_comment = Enum.at(de_article.comments, index)
        assert de_comment.comment == original_comment.comment
      end
    end

    test "translate/2 falls back to the default when a configured locale's translation is empty" do
      # :es is configured at the schema level, but its embedded Fields struct is
      # absent (nil). Translating the whole struct should fall back to the
      # default values rather than overwriting them with nil. Closes #10.
      article =
        struct!(Localize.Translate.Article,
          title: "default title",
          body: "default body",
          translations: struct!(Localize.Translate.Article.Translations)
        )

      es_article = translate(article, :es)

      assert es_article.title == "default title"
      assert es_article.body == "default body"
    end
  end

  describe "with free map translations" do
    setup do
      # Only has translations for :es and :fr
      [comment: build(:comment)]
    end

    test "translate/3 returns the translation of a field",
         %{comment: comment} do
      assert translate(comment, :comment, :es) == comment.transcriptions["es"]["comment"]
    end

    test "translate/3 falls back to the default value if the field is not translated",
         %{comment: comment} do
      assert translate(comment, :comment, :non_existing_locale) == comment.comment
    end

    test "translate!/3 fails if the field is not translated",
         %{comment: comment} do
      expected_error = "translation doesn't exist for field ':comment' in locale :de"

      assert_raise RuntimeError, expected_error, fn ->
        translate!(comment, :comment, :de)
      end
    end

    test "translate/2 translates the whole struct",
         %{comment: comment} do
      fr_comment = translate(comment, :fr)

      assert fr_comment.comment == comment.transcriptions["fr"]["comment"]
    end
  end

  describe "with default locale" do
    setup do
      # Only has translations for :es and :fr
      [book: build(:book)]
    end

    test "has a default locale of :en" do
      assert Localize.Translate.Book.__trans__(:default_locale) == :en
    end

    test "translate/2 translates the whole book struct",
         %{book: book} do
      fr_book = translate(book, :fr)

      assert fr_book.title == book.translations.fr.title
      assert fr_book.body == book.translations.fr.body
    end

    test "translate/2 translates the whole book struct to the default locale",
         %{book: book} do
      en_book = translate(book, :de)

      assert en_book.title == book.title
      assert en_book.body == book.body

      en_book = translate(book, [:de])

      assert en_book.title == book.title
      assert en_book.body == book.body
    end

    test "translate/2 translates the whole book struct via a fallback chain",
         %{book: book} do
      fr_book = translate(book, [:de, :fr, :en])

      assert fr_book.title == book.translations.fr.title
      assert fr_book.body == book.translations.fr.body
    end

    test "translate/2 translates the book to the default locale in a fallback chain",
         %{book: book} do
      en_book = translate(book, [:de, :en, :fr])

      assert en_book.title == book.title
      assert en_book.body == book.body
    end

    test "translate/2 translates the book to the default locale in an unresolved fallback chain",
         %{book: book} do
      en_book = translate(book, [:de, :it])

      assert en_book.title == book.title
      assert en_book.body == book.body
    end
  end

  describe "with LanguageTag and CLDR parent walking" do
    setup do
      [article: build(:article)]
    end

    test "translate/3 accepts a LanguageTag and walks parents",
         %{article: article} do
      # Article has translations for :es and :fr only. Article translates fields
      # using LanguageTag for `:"en-AU"` should walk parents to find a match.
      {:ok, tag} = Localize.LanguageTag.new("en-AU")
      # No `en-AU`/`en-001`/`en` translation → falls back to the base value.
      assert translate(article, :title, tag) == article.title
    end

    test "translate/3 falls back through parent locales",
         %{article: article} do
      # Build a tag for `:"es-419"` (Latin American Spanish). Its parent chain is
      # `:"es-419"` → `:es-419` parents → `:es`. Article has `:es` translations
      # so the chain should resolve.
      {:ok, tag} = Localize.LanguageTag.new("es-419")
      assert translate(article, :title, tag) == article.translations.es.title
    end

    test "translate/2 with a LanguageTag translates the whole struct via the chain",
         %{article: article} do
      {:ok, tag} = Localize.LanguageTag.new("es-419")
      translated = translate(article, tag)
      assert translated.title == article.translations.es.title
      assert translated.body == article.translations.es.body
    end

    test "translate/1 uses Localize.get_locale/0 as default",
         %{article: article} do
      Localize.with_locale("fr", fn ->
        translated = translate(article)
        assert translated.title == article.translations.fr.title
      end)
    end

    test "translate/2 with a field name uses current locale",
         %{article: article} do
      Localize.with_locale("es", fn ->
        assert translate(article, :title) == article.translations.es.title
      end)
    end

    test ":locales option accepts LanguageTag values, stored as resolved_locale_id" do
      {:ok, tag} = Localize.LanguageTag.new("en-AU")
      result = Localize.Translate.trans_locales(locales: [:en, tag, :fr])

      assert :"en-AU" in result
      assert :en in result
      assert :fr in result
    end

    test ":locales list deduplicates after normalisation" do
      {:ok, tag} = Localize.LanguageTag.new("en")
      result = Localize.Translate.trans_locales(locales: [:en, tag, :en])
      assert result == [:en]
    end
  end
end
