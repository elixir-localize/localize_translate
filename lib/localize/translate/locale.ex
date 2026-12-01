defmodule Localize.Translate.Locale do
  @moduledoc false

  # Single entry point for locale handling. Every locale value (atom, string, or
  # `Localize.LanguageTag`) is resolved by `Localize.LanguageTag.new/1` to the CLDR
  # locale it names, its `resolved_locale_id`, and locales are compared by that id only.
  # `Localize.Locale.fallback_chain/2` is given only that id, for its CLDR parents.
  # Both are independent of the locales Localize is configured for, so a translation is
  # stored and read under the locale it was given for: with only `en` and `fr`
  # configured, `pt-BR` is `:pt`, while `Localize.validate_locale/1` matches it to `:en`
  # (its `matched_locale_id`, which is never read here). A tag gives its own
  # `resolved_locale_id`, which is never a matched one; a tag without one, such as one
  # from `Localize.LanguageTag.parse/1`, is not a locale.
  #
  # Locale identifiers are a bounded set defined by CLDR, not free-form keys, so every
  # input is validated. An invalid one is never raised at runtime: `expand/2` returns it
  # as an error, and `expand_valid/2` leaves it out of the chain. Only `normalise!/1`,
  # which validates schema options at compile time, raises.

  alias Localize.LanguageTag

  @typedoc """
  Any value accepted as a locale: a `LanguageTag`, an atom, or a string. Lists of these
  are also accepted by `expand/1,2`.
  """
  @type input :: LanguageTag.t() | atom() | String.t()

  @doc """
  Returns the current locale as a `LanguageTag`.

  Thin wrapper over `Localize.get_locale/0` provided so internal callers don't pull in
  the `Localize` alias.
  """
  @spec current() :: LanguageTag.t()
  def current do
    Localize.get_locale()
  end

  @doc """
  Validates `locale` and returns the CLDR locale it names, as an atom.

  Raises `Localize.InvalidLocaleError` if the input cannot be resolved to a CLDR locale.
  """
  @spec normalise!(input()) :: atom()
  def normalise!(locale) do
    case normalise(locale) do
      {:ok, locale_id} -> locale_id
      {:error, exception} -> raise exception
    end
  end

  @doc """
  Validates `locale` and returns the CLDR locale it names, as an atom: the
  `resolved_locale_id` `Localize.LanguageTag.new/1` resolves it to, whatever locales
  Localize is configured for. A tag gives its own `resolved_locale_id`.

  Returns `{:ok, locale_id}`, or `{:error, exception}` when `locale` (including `nil`) is
  not a valid locale or resolves to the CLDR root, `und`.
  """
  @spec normalise(input() | nil) :: {:ok, atom()} | {:error, Exception.t()}
  def normalise(locale) do
    case language_tag(locale) do
      {:ok, %LanguageTag{resolved_locale_id: :und}} ->
        no_cldr_data(locale)

      {:ok, %LanguageTag{resolved_locale_id: locale_id}} when is_atom(locale_id) ->
        {:ok, locale_id}

      _error ->
        invalid_locale(locale)
    end
  end

  defp language_tag(%LanguageTag{resolved_locale_id: locale_id} = tag)
       when is_atom(locale_id) and not is_nil(locale_id) do
    {:ok, tag}
  end

  defp language_tag(locale) when is_binary(locale) do
    LanguageTag.new(locale)
  end

  defp language_tag(locale) when is_atom(locale) and not is_nil(locale) do
    LanguageTag.new(Atom.to_string(locale))
  end

  defp language_tag(_locale) do
    :error
  end

  # The locale is named as given, as `Localize.validate_locale/1` names it: a string or
  # an atom as its text, anything else inspected.
  defp invalid_locale(locale) when is_binary(locale) do
    {:error, Localize.InvalidLocaleError.exception(locale_id: locale)}
  end

  defp invalid_locale(locale) when is_atom(locale) and not is_nil(locale) do
    {:error, Localize.InvalidLocaleError.exception(locale_id: Atom.to_string(locale))}
  end

  defp invalid_locale(locale) do
    {:error, Localize.InvalidLocaleError.exception(locale_id: inspect(locale))}
  end

  @doc """
  Validates every locale in `locales` and returns the CLDR locales they name, as atoms,
  deduplicated in input order.

  Returns `{:ok, locale_ids}`, or `{:error, exception}` for the first entry that is not
  a valid locale, as `normalise/1` refuses it. A value that is not a list is refused
  too.
  """
  @spec normalise_list([input()]) :: {:ok, [atom()]} | {:error, Exception.t()}
  def normalise_list(locales) when is_list(locales) do
    locales
    |> Enum.reduce_while({:ok, []}, &normalise_into/2)
    |> finish_list()
  end

  def normalise_list(locales) do
    {:error, ArgumentError.exception("expected a list of locales, got: #{inspect(locales)}")}
  end

  @doc """
  Validates every locale in `locales` as `normalise_list/1` does, raising the exception
  for the first entry that is not a valid locale. `nil` is returned unchanged.
  """
  @spec normalise_list!([input()] | nil) :: [atom()] | nil
  def normalise_list!(nil) do
    nil
  end

  def normalise_list!(locales) do
    case normalise_list(locales) do
      {:ok, locale_ids} -> locale_ids
      {:error, exception} -> raise exception
    end
  end

  defp normalise_into(locale, {:ok, locale_ids}) do
    case normalise(locale) do
      {:ok, locale_id} -> {:cont, {:ok, [locale_id | locale_ids]}}
      {:error, _exception} = error -> {:halt, error}
    end
  end

  defp finish_list({:ok, locale_ids}) do
    unique =
      locale_ids
      |> Enum.reverse()
      |> Enum.uniq()

    {:ok, unique}
  end

  defp finish_list({:error, _exception} = error) do
    error
  end

  # A locale CLDR has no data for resolves to the root, `und`, whose chain is empty.
  # Every such locale would share that one key, so it is not a locale translations can
  # be stored or read under.
  defp no_cldr_data(locale) do
    invalid_locale(locale)
  end

  @doc """
  Validates a key a translation container stores translations under, and reports
  whether it is the key reads look the locale up under.

  The key and its locale's CLDR id are each made a tag with `Localize.LanguageTag.new/1`
  and compared by their requested subtags, so `"es_ES"`, `"es-ES"` and `"en-US"` name
  another request than `:es` and `:en`. A key with the same subtags is then checked
  against the id's tag written with `Localize.LanguageTag.to_string/1`.

  Returns `{:ok, locale_id, canonical?}`, or `{:error, exception}` when the key is not
  a valid locale or resolves to the CLDR root, `und`.
  """
  @spec stored_key(term()) :: {:ok, atom(), boolean()} | {:error, Exception.t()}
  def stored_key(key) when is_binary(key) or (is_atom(key) and not is_nil(key)) do
    case language_tag(key) do
      {:ok, %LanguageTag{resolved_locale_id: locale_id} = key_tag}
      when is_atom(locale_id) and locale_id not in [nil, :und] ->
        {:ok, locale_id, canonical_key?(key, key_tag, locale_id)}

      _error ->
        invalid_locale(key)
    end
  end

  def stored_key(key) do
    invalid_locale(key)
  end

  defp canonical_key?(key, key_tag, locale_id) do
    case same_request(key_tag, locale_id) do
      {:ok, %LanguageTag{} = id_tag} -> written_as?(key, id_tag)
      _other_request_or_error -> false
    end
  end

  # The id's tag when the key's tag asks for the same subtags, so `"es-ES"` is another
  # request than `:es` although both resolve to `:es`.
  defp same_request(key_tag, locale_id) do
    with {:ok, id_tag} <- LanguageTag.new(Atom.to_string(locale_id)),
         {:ok, subtags} <- LanguageTag.requested_subtags(key_tag),
         {:ok, ^subtags} <- LanguageTag.requested_subtags(id_tag) do
      {:ok, id_tag}
    end
  end

  # The one place a locale is compared as text, at the storage boundary: a jsonb
  # container is read in SQL by the exact text of its key (`translations->'es'`), and
  # tags cannot see letter case or an alias (`"ES"` and `"iw"` make the same tags as
  # `"es"` and `"he"`), so a key reads find is the id's tag written out.
  defp written_as?(key, id_tag) do
    to_string(key) == LanguageTag.to_string(id_tag)
  end

  @doc """
  Expands `input` into a CLDR-aware locale fallback chain.

  Each input is resolved to its CLDR locale and that locale's parents by
  `Localize.Locale.fallback_chain/1` (e.g. `:"en-AU"` → `:"en-001"` → `:en`, stopping
  before the `:und` root), whatever locales Localize is configured for. Lists are flattened, validated
  per-element, and deduplicated in input order.

  When `supported` is a non-empty list, the chain is filtered to only those locales —
  use this to drop parents that the schema doesn't actually carry translations for.
  Pass `nil` (or an empty list) to skip filtering.

  Returns `{:ok, chain}`, or `{:error, exception}` for the first input that is not a
  valid locale or resolves to the CLDR root, `und`. `nil` is not a locale, alone or in
  a list.
  """
  @spec expand(input() | [input()] | nil, [atom()] | nil) ::
          {:ok, [atom()]} | {:error, Exception.t()}
  def expand(input, supported \\ nil) do
    input
    |> wrap_input()
    |> Enum.reduce_while({:ok, []}, &expand_into/2)
    |> finish_chain(supported)
  end

  @doc """
  Expands `input` into a fallback chain as `expand/2` does, leaving out every input that
  is not a valid locale.

  An invalid locale has no translations, so leaving it out gives the same result as
  looking it up: the chain moves on to the next locale, or to the base value when none
  is left. Use this where a locale comes from a request and the caller wants a value,
  not an error.
  """
  @spec expand_valid(input() | [input()] | nil, [atom()] | nil) :: [atom()]
  def expand_valid(input, supported \\ nil)

  def expand_valid(nil, _supported) do
    []
  end

  def expand_valid(input, supported) do
    input
    |> List.wrap()
    |> Enum.flat_map(&valid_chain/1)
    |> build_chain(supported)
  end

  # `List.wrap(nil)` is `[]`, which would let a bare `nil` through as an empty chain.
  defp wrap_input(nil) do
    [nil]
  end

  defp wrap_input(input) do
    List.wrap(input)
  end

  defp expand_into(input, {:ok, chains}) do
    case expand_one(input) do
      {:ok, chain} -> {:cont, {:ok, [chain | chains]}}
      {:error, _exception} = error -> {:halt, error}
    end
  end

  defp finish_chain({:ok, chains}, supported) do
    chain =
      chains
      |> Enum.reverse()
      |> Enum.concat()
      |> build_chain(supported)

    {:ok, chain}
  end

  defp finish_chain({:error, _exception} = error, _supported) do
    error
  end

  defp valid_chain(input) do
    case expand_one(input) do
      {:ok, chain} -> chain
      {:error, _exception} -> []
    end
  end

  defp build_chain(chain, supported) do
    chain
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> filter_supported(supported)
  end

  # The locale is resolved by `normalise/1`, which refuses one that resolves to the
  # root, `und`; `expand_valid/2` leaves it out. `nil` is not a locale, and is an
  # error. The CLDR locale id is then its own key in `fallback_chain/2`.
  defp expand_one(input) do
    with {:ok, locale_id} <- normalise(input) do
      Localize.Locale.fallback_chain(locale_id)
    end
  end

  defp filter_supported(chain, nil) do
    chain
  end

  defp filter_supported(chain, []) do
    chain
  end

  defp filter_supported(chain, list) when is_list(list) do
    Enum.filter(chain, &(&1 in list))
  end
end
