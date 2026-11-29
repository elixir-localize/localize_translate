defmodule Localize.Translate.NegotiatedTagTest do
  # Not async: `Localize.put_supported_locales/1` changes the supported locales for every
  # process, so this module runs after the async ones and restores them when it is done.
  use ExUnit.Case, async: false

  alias Localize.Translate

  setup do
    original = Localize.supported_locales()
    Localize.put_supported_locales([:en, :fr])

    on_exit(fn ->
      Localize.put_supported_locales(original)
    end)
  end

  test "reads a validated tag's resolved_locale_id, never the configured locale it matched" do
    {:ok, validated} = Localize.validate_locale("pt-BR")

    assert validated.matched_locale_id == :en
    assert Translate.locale_id(validated) == {:ok, :pt}
    assert Translate.locale_chain(validated) == {:ok, [:pt]}
  end

  test "resolves a string the configured locales do not hold to its CLDR locale" do
    assert Translate.locale_id("pt-BR") == {:ok, :pt}
  end
end
