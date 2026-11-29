defmodule Localize.Translate.LocaleChainTest do
  use ExUnit.Case, async: true

  alias Localize.Translate
  alias Localize.Translate.{Article, QueryBuilder}

  describe "locale_id/1" do
    test "returns the canonical CLDR locale id for an atom, a string or a tag" do
      {:ok, tag} = Localize.LanguageTag.new("es-419")

      assert Translate.locale_id("fr_CA") == {:ok, :"fr-CA"}
      assert Translate.locale_id(:"fr-CA") == {:ok, :"fr-CA"}
      assert Translate.locale_id(tag) == {:ok, :"es-419"}
    end

    test "folds a language's default region into the language" do
      assert Translate.locale_id("en-US") == {:ok, :en}
      assert Translate.locale_id("es_ES") == {:ok, :es}
    end

    test "refuses a value that is not a locale" do
      for value <- [nil, "", :"", 42, %{}, "not a locale", [:en]] do
        assert {:error, %Localize.InvalidLocaleError{}} = Translate.locale_id(value),
               inspect(value)
      end
    end

    test "refuses a parsed tag, which has no resolved locale" do
      {:ok, parsed} = Localize.LanguageTag.parse("pt-BR")

      assert {:error, %Localize.InvalidLocaleError{}} = Translate.locale_id(parsed)
    end

    test "refuses a script CLDR has no locale for, which resolves to und" do
      assert {:error, %Localize.InvalidLocaleError{}} = Translate.locale_id("ru-Latn")
    end

    test "refuses a language CLDR has no data for, which would resolve to und" do
      for value <- ["tlh", "qaa", "und", :und] do
        assert {:error, %Localize.InvalidLocaleError{}} = Translate.locale_id(value),
               inspect(value)
      end
    end
  end

  describe "locale_chain/2 and the CLDR root" do
    test "refuses a locale that resolves to und" do
      for value <- ["tlh", ["tlh", :es], :und] do
        assert {:error, %Localize.InvalidLocaleError{}} = Translate.locale_chain(value),
               inspect(value)
      end
    end
  end

  describe "locale_chain/2" do
    test "walks the CLDR parent chain of a locale given as an atom, a string or a tag" do
      {:ok, tag} = Localize.LanguageTag.new("es-419")

      assert Translate.locale_chain(:"fr-CA") == {:ok, [:"fr-CA", :fr]}
      assert Translate.locale_chain("fr-CA") == {:ok, [:"fr-CA", :fr]}
      assert Translate.locale_chain(tag) == {:ok, [:"es-419", :es]}
    end

    test "expands a list in order and removes duplicates" do
      assert Translate.locale_chain([:"fr-CA", :fr, :es, :"es-419"]) ==
               {:ok, [:"fr-CA", :fr, :es, :"es-419"]}
    end

    test "is empty for an empty list" do
      assert Translate.locale_chain([]) == {:ok, []}
    end

    test "refuses a locale that is not valid, alone or in a list" do
      for value <- [nil, "", :"", 42, %{}, "not a locale", [nil], [:es, "not a locale"]] do
        assert {:error, %Localize.InvalidLocaleError{}} = Translate.locale_chain(value),
               inspect(value)
      end
    end

    test "filters the chain to the supported locales" do
      assert Translate.locale_chain(:"en-AU", supported: [:en, :es]) == {:ok, [:en]}

      assert Translate.locale_chain([:de, :es], supported: Article.__trans__(:locales)) ==
               {:ok, [:es]}
    end

    test "resolves :supported entries given as strings, atoms or tags before filtering" do
      {:ok, tag} = Localize.LanguageTag.new("pt-BR")

      for supported <- [
            ["en", "pt"],
            [:en, :pt],
            ["en", tag],
            ["EN", "pt_BR"],
            [:en, "pt-PT", :pt]
          ] do
        assert Translate.locale_chain("pt-br", supported: supported, default_locale: "en") ==
                 {:ok, [:pt]},
               inspect(supported)
      end

      assert Translate.locale_chain(:"fr-CA", supported: ["fr_CA"]) == {:ok, [:"fr-CA"]}

      assert Translate.locale_chain(:"en-AU", supported: ["en-AU", "en-US"]) ==
               {:ok, [:"en-AU", :en]}
    end

    test "refuses a :supported entry that is not a valid locale rather than dropping it" do
      for entry <- ["not a locale", "", nil, 42, :"", "tlh"] do
        assert {:error, %Localize.InvalidLocaleError{}} =
                 Translate.locale_chain(:es, supported: ["es", entry]),
               inspect(entry)
      end
    end

    test "refuses :supported or options that are not a list" do
      for options <- [[supported: :en], [supported: "en"], [supported: %{}], nil, :bad] do
        assert {:error, %ArgumentError{}} = Translate.locale_chain(:"fr-CA", options),
               inspect(options)
      end
    end

    test "keeps the whole chain when :supported is nil or empty" do
      for options <- [[], [supported: nil], [supported: []]] do
        assert Translate.locale_chain(:"fr-CA", options) == {:ok, [:"fr-CA", :fr]},
               inspect(options)
      end
    end

    test "is the chain the query builder sends to SQL" do
      supported = Article.__trans__(:locales)

      for locale <- [:"es-419", [:de, :es], "fr-CA"] do
        expected = QueryBuilder.list_to_sql_array(locale, supported)
        {:ok, chain} = Translate.locale_chain(locale, supported: supported)

        assert Enum.map(chain, &Atom.to_string/1) == expected, inspect(locale)
      end
    end
  end
end
