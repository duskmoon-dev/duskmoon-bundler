defmodule DuskmoonBundler.JsCheckTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias Mix.Tasks.DuskmoonBundler.Js.Format

  @tmp_dir "tmp/js_check_test_#{:erlang.unique_integer([:positive])}"

  setup do
    File.mkdir_p!(@tmp_dir)
    on_exit(fn -> File.rm_rf!(@tmp_dir) end)
    original_root = Application.get_env(:duskmoon_bundler, :root)
    original_lint = Application.get_env(:duskmoon_bundler, :lint)
    original_format = Application.get_env(:duskmoon_bundler, :format)
    original_sources = Application.get_env(:duskmoon_bundler, :sources)
    Application.put_env(:duskmoon_bundler, :root, @tmp_dir)

    on_exit(fn ->
      if original_root,
        do: Application.put_env(:duskmoon_bundler, :root, original_root),
        else: Application.delete_env(:duskmoon_bundler, :root)

      if original_lint,
        do: Application.put_env(:duskmoon_bundler, :lint, original_lint),
        else: Application.delete_env(:duskmoon_bundler, :lint)

      if original_format,
        do: Application.put_env(:duskmoon_bundler, :format, original_format),
        else: Application.delete_env(:duskmoon_bundler, :format)

      if original_sources,
        do: Application.put_env(:duskmoon_bundler, :sources, original_sources),
        else: Application.delete_env(:duskmoon_bundler, :sources)
    end)

    :ok
  end

  test "reports parser errors in syntax lint mode" do
    File.write!(Path.join(@tmp_dir, "broken.ts"), "const = ;\n")

    output =
      capture_io(:stderr, fn ->
        catch_exit(Mix.Tasks.DuskmoonBundler.Js.Check.run([]))
      end)

    assert output =~ "error"
    assert output =~ "broken.ts"
  end

  test "named profiles isolate discovery, formatting and lint rules" do
    profile = :js_check_profile
    original = Application.get_env(:duskmoon_bundler, profile)

    on_exit(fn ->
      if original,
        do: Application.put_env(:duskmoon_bundler, profile, original),
        else: Application.delete_env(:duskmoon_bundler, profile)
    end)

    File.write!(Path.join(@tmp_dir, "outside.ts"), "const = ;\n")
    scoped = Path.join(@tmp_dir, "scoped")
    vendor = Path.join(scoped, "vendor")
    File.mkdir_p!(vendor)
    File.write!(Path.join(vendor, "untouched.mjs"), "const = ;\n")
    source = Path.join(scoped, "app.mjs")
    File.write!(source, "export const value={ answer:42 };\n")

    Application.put_env(:duskmoon_bundler, profile,
      root: scoped,
      sources: ["**/*.mjs"],
      ignore: ["vendor/**"],
      format: [bracket_spacing: false],
      lint: [rules: %{"no-debugger" => :deny}]
    )

    capture_io(fn -> Format.run(["js_check_profile"]) end)
    assert File.read!(source) == "export const value = {answer: 42};\n"
    assert File.read!(Path.join(vendor, "untouched.mjs")) == "const = ;\n"

    output = capture_io(fn -> Mix.Tasks.DuskmoonBundler.Js.Check.run(["js_check_profile"]) end)
    assert output =~ "All 1 files formatted"

    File.write!(source, "debugger;\n")

    output =
      capture_io(:stderr, fn ->
        assert catch_exit(Mix.Tasks.DuskmoonBundler.Js.Check.run(["js_check_profile"])) ==
                 {:shutdown, 1}
      end)

    assert output =~ "no-debugger"
  end

  test "named build output formats use global formatter options" do
    profile = :js_check_output_profile
    original = Application.get_env(:duskmoon_bundler, profile)

    on_exit(fn ->
      if original,
        do: Application.put_env(:duskmoon_bundler, profile, original),
        else: Application.delete_env(:duskmoon_bundler, profile)
    end)

    source = Path.join(@tmp_dir, "app.mjs")
    Application.put_env(:duskmoon_bundler, :format, bracket_spacing: false)

    for output_format <- [:esm, :iife, :cjs] do
      File.write!(source, "export const value={ answer:42 };\n")

      Application.put_env(:duskmoon_bundler, profile,
        root: @tmp_dir,
        sources: ["**/*.mjs"],
        format: output_format,
        lint: [rules: %{}]
      )

      capture_io(fn -> Format.run(["js_check_output_profile"]) end)
      assert File.read!(source) == "export const value = {answer: 42};\n"

      output =
        capture_io(fn -> Mix.Tasks.DuskmoonBundler.Js.Check.run(["js_check_output_profile"]) end)

      assert output =~ "All 1 files formatted"
      assert DuskmoonBundler.Config.build(profile).format == output_format
    end
  end

  test "type-aware check reports tsgolint diagnostics" do
    File.write!(Path.join(@tmp_dir, "typed.ts"), "export const value = Promise.resolve(1)\n")
    tsgolint = fake_tsgolint!(@tmp_dir)

    Application.put_env(:duskmoon_bundler, :lint,
      tsgolint: tsgolint,
      rules: %{"typescript/no-floating-promises" => :deny}
    )

    output =
      capture_io(:stderr, fn ->
        catch_exit(Mix.Tasks.DuskmoonBundler.Js.Check.run(["--type-aware"]))
      end)

    assert output =~ "floating promise"
    assert output =~ "typescript/no-floating-promises"
  end

  test "type-check diagnostics are promoted to errors" do
    diagnostic = %{
      rule: "typescript/TS2322",
      severity: :warn,
      file: "typed.ts",
      message: "Type number is not assignable to type string."
    }

    assert %{severity: :deny} =
             DuskmoonBundler.JS.Check.promote_type_check_diagnostic(diagnostic, type_check: true)
  end

  test "type-aware check forwards only typescript rules to tsgolint" do
    File.write!(Path.join(@tmp_dir, "typed.ts"), "export const value = 1\n")
    tsgolint = fake_tsgolint_capture!(@tmp_dir)

    Application.put_env(:duskmoon_bundler, :lint,
      tsgolint: tsgolint,
      rules: %{
        "correctness" => :deny,
        "suspicious" => :deny,
        "no-console" => :warn,
        "typescript/no-floating-promises" => :warn
      }
    )

    capture_io(fn ->
      Mix.Tasks.DuskmoonBundler.Js.Check.run(["--type-aware"])
    end)

    payload = @tmp_dir |> Path.join("payload.json") |> File.read!() |> Jason.decode!()
    assert [%{"rules" => [%{"name" => "no-floating-promises"}]}] = payload["configs"]
  end

  test "type-aware check submits framework single-file component scripts as virtual files" do
    File.write!(Path.join(@tmp_dir, "app.ts"), "import './Component.vue'\n")

    File.write!(
      Path.join(@tmp_dir, "Component.vue"),
      "<script setup lang=\"ts\">const vueValue: string = 'ok'</script>\n"
    )

    File.write!(
      Path.join(@tmp_dir, "Widget.svelte"),
      "<script lang=\"ts\">const svelteValue: string = 'ok'</script>\n"
    )

    tsgolint = fake_tsgolint_capture!(@tmp_dir)

    Application.put_env(:duskmoon_bundler, :sources, ["**/*.{js,ts,jsx,tsx,vue,svelte}"])
    Application.put_env(:duskmoon_bundler, :lint, tsgolint: tsgolint, rules: %{})

    capture_io(fn ->
      Mix.Tasks.DuskmoonBundler.Js.Check.run(["--type-aware"])
    end)

    payload = @tmp_dir |> Path.join("payload.json") |> File.read!() |> Jason.decode!()
    assert [%{"file_paths" => file_paths}] = payload["configs"]
    basenames = Enum.map(file_paths, &Path.basename/1)

    assert "app.ts" in basenames
    assert "Component.vue.script0.ts" in basenames
    assert "Widget.svelte.script0.ts" in basenames

    overrides = payload["source_overrides"]
    assert overrides[Path.expand(Path.join(@tmp_dir, "Component.vue.script0.ts"))] =~ "vueValue"

    assert overrides[Path.expand(Path.join(@tmp_dir, "Widget.svelte.script0.ts"))] =~
             "svelteValue"
  end

  defp fake_tsgolint!(dir) do
    path = Path.join(dir, "tsgolint")

    File.write!(path, """
    #!/bin/sh
    elixir -e 'json = ~s({"rule":"no-floating-promises","message":{"description":"floating promise"},"file_path":"typed.ts","range":{"pos":0,"end":5}}); size = byte_size(json); File.write!("/dev/stdout", <<size::32-little, 1, json::binary>>)'
    """)

    File.chmod!(path, 0o755)
    path
  end

  defp fake_tsgolint_capture!(dir) do
    path = Path.join(dir, "tsgolint-capture")
    payload_path = Path.join(dir, "payload.json")

    File.write!(path, """
    #!/bin/sh
    cat > #{payload_path}
    """)

    File.chmod!(path, 0o755)
    path
  end
end
