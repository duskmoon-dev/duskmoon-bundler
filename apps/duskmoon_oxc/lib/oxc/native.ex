defmodule OXC.Native do
  @moduledoc false

  native_version = Mix.Project.config()[:version]

  build_from_source =
    OXC.NativePolicy.force_build!(
      :duskmoon_oxc,
      "OXC_EX_BUILD",
      native_version,
      :rustler_precompiled
    )

  OXC.NativeDownload.with_retries(fn ->
    use RustlerPrecompiled,
      otp_app: :duskmoon_oxc,
      crate: "oxc_ex_nif",
      base_url: {OXC.NativeURL, :url},
      max_retries: 0,
      force_build: build_from_source,
      targets: ~w(
        aarch64-apple-darwin
        aarch64-unknown-linux-gnu
        aarch64-unknown-linux-musl
        x86_64-apple-darwin
        x86_64-pc-windows-gnu
        x86_64-unknown-freebsd
        x86_64-unknown-linux-gnu
        x86_64-unknown-linux-musl
      ),
      version: native_version
  end)

  @spec parse(iodata(), String.t()) :: {:ok, map()} | {:error, list()}
  def parse(_source, _filename), do: :erlang.nif_error(:nif_not_loaded)

  @spec valid(iodata(), String.t()) :: boolean()
  def valid(_source, _filename), do: :erlang.nif_error(:nif_not_loaded)

  @spec transform(iodata(), String.t(), map()) :: {:ok, String.t() | map()} | {:error, list()}
  def transform(_source, _filename, _opts), do: :erlang.nif_error(:nif_not_loaded)

  @spec minify(iodata(), String.t(), map()) :: {:ok, String.t()} | {:error, list()}
  def minify(_source, _filename, _opts), do: :erlang.nif_error(:nif_not_loaded)

  @spec bundle([{String.t(), iodata()}], map()) ::
          {:ok, String.t() | map()} | {:error, [String.t()]}
  def bundle(_files, _opts), do: :erlang.nif_error(:nif_not_loaded)

  @spec bundle_entry(String.t(), map()) :: {:ok, String.t() | map()} | {:error, [String.t()]}
  def bundle_entry(_entry, _opts), do: :erlang.nif_error(:nif_not_loaded)

  @spec bundle_run(map()) :: {:ok, map()} | {:error, [map()]}
  def bundle_run(_opts), do: :erlang.nif_error(:nif_not_loaded)

  @spec select(iodata(), String.t(), list()) :: {:ok, list()} | {:error, [String.t()]}
  def select(_source, _filename, _spec), do: :erlang.nif_error(:nif_not_loaded)

  @spec transform_many([{iodata(), String.t()}], map()) :: list()
  def transform_many(_inputs, _opts), do: :erlang.nif_error(:nif_not_loaded)

  @spec codegen(map()) :: {:ok, String.t()} | {:error, list()}
  def codegen(_ast), do: :erlang.nif_error(:nif_not_loaded)
end
