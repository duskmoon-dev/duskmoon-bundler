defmodule DuskmoonBundler.JS.FormatTest do
  use ExUnit.Case, async: false

  alias DuskmoonBundler.JS.Format

  @profile :js_format_test_profile

  setup do
    original =
      for key <- [:format, @profile], into: %{} do
        {key, Application.fetch_env(:duskmoon_bundler, key)}
      end

    Enum.each(Map.keys(original), &Application.delete_env(:duskmoon_bundler, &1))

    on_exit(fn ->
      Enum.each(original, fn
        {key, {:ok, value}} -> Application.put_env(:duskmoon_bundler, key, value)
        {key, :error} -> Application.delete_env(:duskmoon_bundler, key)
      end)
    end)

    dir = Path.join(System.tmp_dir!(), "js_format_test_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    {:ok, dir: dir}
  end

  for output_format <- [:esm, :iife, :cjs] do
    @output_format output_format

    test "#{output_format} profile output preserves global formatter options", %{dir: dir} do
      Application.put_env(:duskmoon_bundler, @profile, format: @output_format)
      Application.put_env(:duskmoon_bundler, :format, bracket_spacing: false)

      File.cd!(dir, fn ->
        assert Format.load_config(@profile) == [bracket_spacing: false]
        assert DuskmoonBundler.Config.build(@profile).format == @output_format
      end)
    end

    test "#{output_format} output falls back to JSON formatter options", %{dir: dir} do
      File.write!(Path.join(dir, ".oxfmtrc.json"), ~s({"singleQuote": true}))
      Application.put_env(:duskmoon_bundler, @profile, format: @output_format)
      Application.put_env(:duskmoon_bundler, :format, @output_format)

      File.cd!(dir, fn ->
        assert Format.load_config(@profile) == [single_quote: true]
        assert Format.load_config() == [single_quote: true]
      end)
    end

    test "#{output_format} output uses formatter defaults without a config file", %{dir: dir} do
      Application.put_env(:duskmoon_bundler, @profile, format: @output_format)
      Application.put_env(:duskmoon_bundler, :format, @output_format)

      File.cd!(dir, fn ->
        assert Format.load_config(@profile) == []
        assert Format.load_config() == []
      end)
    end
  end

  test "profile formatter options override global options and JSON", %{dir: dir} do
    File.write!(Path.join(dir, ".oxfmtrc.json"), ~s({"singleQuote": true}))
    Application.put_env(:duskmoon_bundler, @profile, format: [semi: false])
    Application.put_env(:duskmoon_bundler, :format, bracket_spacing: false)

    File.cd!(dir, fn ->
      assert Format.load_config(@profile) == [semi: false]
    end)
  end

  test "an empty profile formatter config overrides global options", %{dir: dir} do
    Application.put_env(:duskmoon_bundler, @profile, format: [])
    Application.put_env(:duskmoon_bundler, :format, bracket_spacing: false)

    File.cd!(dir, fn ->
      assert Format.load_config(@profile) == []
    end)
  end
end
