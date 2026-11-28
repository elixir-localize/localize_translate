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

  test "resolves a tag again from its canonical id, ignoring a negotiated cldr_locale_id" do
    {:ok, negotiated} = Localize.validate_locale("pt-BR")

    assert negotiated.cldr_locale_id == :en
    assert Translate.locale_id(negotiated) == {:ok, :pt}
    assert Translate.locale_chain(negotiated) == {:ok, [:pt]}
  end
end
