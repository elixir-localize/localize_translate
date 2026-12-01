defmodule Localize.Translate.Store.EmbeddedTest do
  use Localize.Translate.TestCase, async: true

  alias Localize.Translate.Article
  alias Localize.Translate.Store.Embedded

  describe "queryable?/1" do
    test "reports that predicates can be pushed into the data layer" do
      assert Embedded.queryable?(Article) == true
    end
  end

  describe "fetch_translation/4 with a struct container" do
    test "returns the translation for a locale that has one" do
      article = build(:article)

      assert {:ok, title} = Embedded.fetch_translation(article, :es, :title, [])
      assert title == article.translations.es.title
    end

    test "accepts the locale as a string" do
      article = build(:article)

      assert Embedded.fetch_translation(article, "es", :title, []) ==
               Embedded.fetch_translation(article, :es, :title, [])
    end

    test "returns :error for a locale with no translations" do
      article = build(:article)

      assert Embedded.fetch_translation(article, :it, :title, []) == :error
    end

    test "returns :error for an unknown locale that has no atom" do
      article = build(:article)

      assert Embedded.fetch_translation(article, "definitely-not-a-locale", :title, []) == :error
    end

    test "returns :error when the container itself is nil" do
      article = struct!(Article, title: "Title", translations: nil)

      assert Embedded.fetch_translation(article, :es, :title, []) == :error
    end
  end

  describe "fetch_translation/4 with a map container" do
    test "reads string-keyed locales and fields, as a jsonb column loads them" do
      article =
        struct!(Article,
          title: "Title",
          translations: %{"es" => %{"title" => "Título", "body" => "Cuerpo"}}
        )

      assert Embedded.fetch_translation(article, :es, :title, []) == {:ok, "Título"}
      assert Embedded.fetch_translation(article, "es", :body, []) == {:ok, "Cuerpo"}
    end

    test "returns :error for a field the locale does not carry" do
      article = struct!(Article, translations: %{"es" => %{"title" => "Título"}})

      assert Embedded.fetch_translation(article, :es, :body, []) == :error
    end

    test "returns :error for a locale the container does not carry" do
      article = struct!(Article, translations: %{"es" => %{"title" => "Título"}})

      assert Embedded.fetch_translation(article, :fr, :title, []) == :error
    end

    test "reads atom-keyed locales and fields, as a map cast from params holds them" do
      article = struct!(Article, title: "Title", translations: %{es: %{title: "Título"}})

      assert Embedded.fetch_translation(article, :es, :title, []) == {:ok, "Título"}
      assert Embedded.fetch_translation(article, "es", "title", []) == {:ok, "Título"}
      assert Localize.Translate.translate(article, :title, :es) == "Título"
    end
  end

  describe "put_translation/5" do
    test "adds a translation to a locale that already has one" do
      article = struct!(Article, translations: %{"es" => %{"title" => "Título"}})

      assert {:ok, updated} = Embedded.put_translation(article, :es, :body, "Cuerpo", [])
      assert Embedded.fetch_translation(updated, :es, :body, []) == {:ok, "Cuerpo"}
      assert Embedded.fetch_translation(updated, :es, :title, []) == {:ok, "Título"}
    end

    test "adds a locale that the container does not yet carry" do
      article = struct!(Article, translations: %{"es" => %{"title" => "Título"}})

      assert {:ok, updated} = Embedded.put_translation(article, :fr, :title, "Titre", [])
      assert Embedded.fetch_translation(updated, :fr, :title, []) == {:ok, "Titre"}
      assert Embedded.fetch_translation(updated, :es, :title, []) == {:ok, "Título"}
    end

    test "creates the container when it is nil" do
      article = struct!(Article, translations: nil)

      assert {:ok, updated} = Embedded.put_translation(article, :es, :title, "Título", [])
      assert Embedded.fetch_translation(updated, :es, :title, []) == {:ok, "Título"}
    end

    test "overwrites an existing value" do
      article = struct!(Article, translations: %{"es" => %{"title" => "Antiguo"}})

      assert {:ok, updated} = Embedded.put_translation(article, :es, :title, "Nuevo", [])
      assert Embedded.fetch_translation(updated, :es, :title, []) == {:ok, "Nuevo"}
    end

    test "a written translation is readable through translate/3" do
      article = struct!(Article, title: "English title", translations: %{})
      {:ok, updated} = Embedded.put_translation(article, :es, :title, "Título", [])

      assert Localize.Translate.translate(updated, :title, :es) == "Título"
    end

    test "writes under the CLDR locale id however the locale is written" do
      {:ok, tag} = Localize.LanguageTag.new("es-ES")

      for locale <- ["es_ES", "ES", :es, tag] do
        article = struct!(Article, title: "English title", translations: %{})

        assert {:ok, updated} = Embedded.put_translation(article, locale, :title, "Título")
        assert updated.translations == %{"es" => %{"title" => "Título"}}, inspect(locale)
        assert Localize.Translate.translate(updated, :title, "es-ES") == "Título"
      end
    end

    test "writes a struct container's embed under the CLDR locale id" do
      article = build(:article)

      assert {:ok, updated} = Embedded.put_translation(article, "fr_FR", :title, "Titre")
      assert Embedded.fetch_translation(updated, :fr, :title, []) == {:ok, "Titre"}
    end
  end

  describe "locales/2" do
    test "lists the locales of a struct container" do
      article = build(:article)

      assert Enum.sort(Embedded.locales(article, [])) == [:es, :fr]
    end

    test "lists the locales of a map container as atoms" do
      article = struct!(Article, translations: %{"es" => %{}, "fr" => %{}})

      assert Enum.sort(Embedded.locales(article, [])) == [:es, :fr]
    end

    test "lists atom keys of a map container, once each" do
      article = struct!(Article, translations: %{"es" => %{}, es: %{}, "fr-CA": %{}})

      assert Enum.sort(Embedded.locales(article, [])) == [:es, :"fr-CA"]
    end

    test "lists each key as the CLDR locale id its tag resolves to" do
      article =
        struct!(Article,
          translations: %{"es_ES" => %{}, "FR" => %{}, "pt-br" => %{}, "de" => %{}}
        )

      assert Enum.sort(Embedded.locales(article, [])) == [:de, :es, :fr, :pt]
    end

    test "reads a key in another spelling under the CLDR locale id it resolves to" do
      translations = %{"ES" => %{"title" => "Título"}, "FR" => %{"title" => "Titre"}}
      article = struct!(Article, title: "Title", translations: translations)

      assert Localize.Translate.translate(article, :title, :es) == "Título"
      assert Localize.Translate.translate(article, :title, "es-MX") == "Título"
      assert Localize.Translate.translate(article, :title, :fr) == "Titre"
      assert Localize.Translate.translate(article, :title, :de) == "Title"
    end

    test "compares keys in every spelling of a locale as tags, and skips invalid keys" do
      translations = %{
        "es" => %{"title" => "Título"},
        "es-ES" => %{"title" => "Título de España"},
        "es_ES" => %{"title" => "Otro título"},
        "ES" => %{"title" => "Tercer título"},
        "not a locale" => %{"title" => "x"},
        "tlh" => %{"title" => "y"}
      }

      article = struct!(Article, title: "Title", translations: translations)

      assert Embedded.locales(article, []) == [:es]
      assert Localize.Translate.translate(article, :title, :es) == "Título"
      assert Localize.Translate.translate(article, :title, "es-ES") == "Título"
    end

    test "returns an empty list when the container is nil" do
      assert [] = Embedded.locales(struct!(Article, translations: nil), [])
    end

    test "returns an empty list when the container is empty" do
      assert [] = Embedded.locales(struct!(Article, translations: %{}), [])
    end
  end

  describe "malformed containers" do
    test "fetch_translation/4 is a miss for a container or entry that is not a map" do
      for translations <- [
            "garbage",
            42,
            [1],
            %{"es" => "a string"},
            %{"es" => [1]},
            %{"es" => 42}
          ] do
        article = struct!(Article, title: "Title", translations: translations)

        assert Embedded.fetch_translation(article, :es, :title, []) == :error,
               inspect(translations)
      end
    end

    test "fetch_translation/4 is a miss for a locale or field that is not a name" do
      article = struct!(Article, translations: %{"es" => %{"title" => "Título"}})

      for {locale, field} <- [{42, :title}, {:es, 42}, {:es, nil}, {%{}, :title}] do
        assert Embedded.fetch_translation(article, locale, field, []) == :error,
               inspect({locale, field})
      end
    end

    test "translate/3 falls back to the base value instead of raising" do
      for translations <- ["garbage", %{"es" => "a string"}, %{"es" => %{"title" => nil}}] do
        article = struct!(Article, title: "Title", translations: translations)

        assert Localize.Translate.translate(article, :title, :es) == "Title",
               inspect(translations)
      end
    end

    test "locales/2 is empty for a container that is not a map" do
      for translations <- ["garbage", 42, [1]] do
        assert [] = Embedded.locales(struct!(Article, translations: translations), []),
               inspect(translations)
      end
    end

    test "locales/2 leaves out keys that are not known locale names" do
      article =
        struct!(Article, translations: %{"es" => %{}, "definitely-not-an-atom-zz9" => %{}})

      assert Embedded.locales(article, []) == [:es]
    end

    test "put_translation/5 returns an error for a container that is not a map" do
      article = struct!(Article, translations: "garbage")

      assert {:error, %ArgumentError{}} = Embedded.put_translation(article, :es, :title, "T")
    end

    test "put_translation/5 returns an error for a locale entry that is not a map" do
      article = struct!(Article, translations: %{"es" => "a string"})

      assert {:error, %ArgumentError{}} = Embedded.put_translation(article, :es, :title, "T")
    end

    test "put_translation/5 refuses a locale or field a struct container does not define" do
      article = build(:article)

      for {locale, field, exception} <- [
            {:it, :title, ArgumentError},
            {"zz-not-a-locale", :title, Localize.InvalidLocaleError},
            {:es, :nope, ArgumentError},
            {:es, "__struct__", ArgumentError},
            {"__struct__", :title, Localize.InvalidLocaleError}
          ] do
        assert {:error, %^exception{}} = Embedded.put_translation(article, locale, field, "T"),
               inspect({locale, field})
      end

      assert is_struct(article.translations, Article.Translations)
    end

    test "put_translation/5 refuses a nil or empty locale or field on a map container" do
      article = struct!(Article, translations: %{})

      for locale <- [nil, "", :"", 42, "tlh"] do
        assert {:error, %Localize.InvalidLocaleError{}} =
                 Embedded.put_translation(article, locale, :title, "T"),
               inspect(locale)
      end

      for field <- [nil, ""] do
        assert {:error, %ArgumentError{}} = Embedded.put_translation(article, :es, field, "T"),
               inspect(field)
      end
    end

    test "put_translation/5 fills a locale whose entry is nil" do
      article = struct!(Article, translations: %{"es" => nil})

      assert {:ok, updated} = Embedded.put_translation(article, :es, :title, "Título")
      assert Embedded.fetch_translation(updated, :es, :title, []) == {:ok, "Título"}
    end
  end

  describe "store selection" do
    test "a schema defaults to the embedded store" do
      assert Article.__trans__(:store) == Embedded
    end
  end

  describe "default arguments and key styles" do
    test "options may be omitted on fetch_translation/3" do
      article = build(:article)

      assert {:ok, _title} = Embedded.fetch_translation(article, :es, :title)
    end

    test "options may be omitted on locales/1" do
      article = build(:article)

      assert Enum.sort(Embedded.locales(article)) == [:es, :fr]
    end

    test "options may be omitted on put_translation/4" do
      article = struct!(Article, translations: %{})

      assert {:ok, _updated} = Embedded.put_translation(article, :es, :title, "Título")
    end

    test "a nil locale is a miss" do
      article = build(:article)

      assert Embedded.fetch_translation(article, nil, :title, []) == :error
    end

    test "a nil locale is a miss against a map container too" do
      article = struct!(Article, translations: %{"es" => %{"title" => "Título"}})

      assert Embedded.fetch_translation(article, nil, :title, []) == :error
    end

    test "reads a struct container with a string field name" do
      article = build(:article)

      assert Embedded.fetch_translation(article, :es, "title", []) ==
               Embedded.fetch_translation(article, :es, :title, [])
    end

    test "writes into a struct container keeping atom keys" do
      article = build(:article)

      assert {:ok, updated} = Embedded.put_translation(article, :es, :title, "Nuevo", [])
      assert Embedded.fetch_translation(updated, :es, :title, []) == {:ok, "Nuevo"}
      assert is_struct(updated.translations)
    end

    test "writes into a struct container given string locale and field" do
      article = build(:article)

      assert {:ok, updated} = Embedded.put_translation(article, "es", "title", "Nuevo", [])
      assert Embedded.fetch_translation(updated, :es, :title, []) == {:ok, "Nuevo"}
    end
  end
end
