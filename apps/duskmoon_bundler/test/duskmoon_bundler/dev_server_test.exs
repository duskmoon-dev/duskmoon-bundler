defmodule DuskmoonBundler.DevServerTest do
  use ExUnit.Case, async: false
  import Plug.Test
  import Plug.Conn
  import ExUnit.CaptureLog

  alias DuskmoonBundler.HMR.ModuleGraph
  alias DuskmoonBundler.JS.Vendor

  @fixture_dir Path.expand("fixtures", __DIR__)

  defmodule GenerationBarrier do
    def name, do: "generation-barrier"

    def transform(code, path, opts) do
      if Path.basename(path) == "leaf-a.ts" do
        send(Keyword.fetch!(opts, :owner), {:compiling_generation, self()})

        receive do
          :continue_generation -> :ok
        after
          10_000 -> raise "generation compilation barrier timed out"
        end
      end

      {:ok, code}
    end
  end

  setup do
    File.mkdir_p!(Path.join(@fixture_dir, "src"))
    File.write!(Path.join(@fixture_dir, "src/app.ts"), "const x: number = 42")
    File.write!(Path.join(@fixture_dir, "src/style.css"), ".foo { color: red }")

    File.write!(Path.join(@fixture_dir, "src/App.vue"), """
    <template><div>{{ msg }}</div></template>
    <script setup>const msg = 'hi'</script>
    """)

    DuskmoonBundler.Cache.clear()
    DuskmoonBundler.ETS.clear(:duskmoon_bundler_vendor_prebundles)
    ModuleGraph.clear()

    on_exit(fn -> File.rm_rf!(@fixture_dir) end)
    :ok
  end

  defp call_dev_server(path, opts \\ []) do
    init_opts =
      Keyword.merge(
        [root: Path.join(@fixture_dir, "src"), prefix: "/assets"],
        opts
      )

    opts = DuskmoonBundler.DevServer.init(init_opts)
    conn(:get, path) |> DuskmoonBundler.DevServer.call(opts)
  end

  describe "environment defines" do
    test "replaces NODE_ENV in development source alongside import.meta.env" do
      File.write!(Path.join(@fixture_dir, "src/env.ts"), """
      export const nodeMode = process.env.NODE_ENV
      export const mode = import.meta.env.MODE
      """)

      assert %{status: 200, resp_body: code} = call_dev_server("/assets/env.ts")
      assert code =~ ~s(export const nodeMode = "development")
      assert code =~ ~s("MODE": "development")
      refute code =~ "process.env.NODE_ENV"
    end

    test "honors resolved NODE_ENV defines without replacing a local process" do
      File.write!(Path.join(@fixture_dir, "src/env.ts"), """
      export const mode = process.env.NODE_ENV
      export function read(process) { return process.env.NODE_ENV }
      """)

      config =
        DuskmoonBundler.DevServer.init(root: Path.join(@fixture_dir, "src"), prefix: "/assets")

      config = %{config | define: Map.put(config.define, "process.env.NODE_ENV", ~s("preview"))}

      assert %{status: 200, resp_body: code} =
               conn(:get, "/assets/env.ts") |> DuskmoonBundler.DevServer.call(config)

      assert code =~ ~s(export const mode = "preview")
      assert code =~ "return process.env.NODE_ENV"
    end
  end

  describe "HMR endpoints" do
    test "runtime plug initialization preserves server identity across local modules and dependency changes" do
      opts = [root: Path.join(@fixture_dir, "src"), prefix: "/assets"]
      first = DuskmoonBundler.DevServer.init(opts)
      first_conn = conn(:get, "/assets/app.ts") |> DuskmoonBundler.DevServer.call(first)
      assert first_conn.resp_body =~ ~r|createHotContext\("/assets/app\.ts"[,)]|
      File.write!(Path.join(@fixture_dir, "bun.lock"), "changed-runtime-dependencies")
      second = DuskmoonBundler.DevServer.init(opts)
      assert second.vendor_url_token == first.vendor_url_token
      other = DuskmoonBundler.DevServer.init(Keyword.put(opts, :prefix, "/other-assets"))
      refute other.vendor_url_token == first.vendor_url_token
      other_conn = conn(:get, "/other-assets/app.ts") |> DuskmoonBundler.DevServer.call(other)
      assert other_conn.resp_body =~ ~r|createHotContext\("/other-assets/app\.ts"[,)]|
    end

    test "serves HMR client JS" do
      conn = call_dev_server("/@duskmoon_bundler/client.js")

      assert conn.status == 200
      assert conn.resp_body =~ "WebSocket"
      assert get_resp_header(conn, "content-type") |> hd() =~ "javascript"
    end
  end

  describe "public directory" do
    test "serves public files from the root" do
      public_dir = Path.join(@fixture_dir, "public")
      File.mkdir_p!(public_dir)
      File.write!(Path.join(public_dir, "favicon.svg"), "<svg>public</svg>")

      conn = call_dev_server("/favicon.svg", public_dir: public_dir)

      assert conn.status == 200
      assert conn.resp_body == "<svg>public</svg>"
      assert get_resp_header(conn, "content-type") |> hd() =~ "image/svg"
    end

    test "does not allow public path traversal" do
      File.write!(Path.join(@fixture_dir, "secret.txt"), "secret")
      public_dir = Path.join(@fixture_dir, "public")
      File.mkdir_p!(public_dir)

      conn = call_dev_server("/../secret.txt", public_dir: public_dir)

      assert conn.status == nil
    end
  end

  describe "vendor modules" do
    test "vendor chunks and generations survive umbrella child reloads" do
      # Mix changes the VM-wide working directory and project stack during reload.
      dir =
        Path.join(
          System.tmp_dir!(),
          "vendor-umbrella-#{Base.encode16(:crypto.strong_rand_bytes(8))}"
        )

      File.mkdir!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)

      probe = Path.expand("../support/vendor_umbrella.exs", __DIR__)
      ebin = Path.expand("lib/*/ebin", Mix.Project.build_path())

      {output, status} =
        System.cmd("elixir", ["--erl", "+S 2:2", "-pa", ebin, probe],
          cd: dir,
          env: [{"MIX_BUILD_ROOT", nil}, {"MIX_BUILD_PATH", nil}, {"MIX_ENV", "dev"}],
          stderr_to_stdout: true
        )

      assert status == 0, output
    end

    @tag :vendor_generation
    test "concurrent descendants retain the entry vendor graph while installed dependencies change" do
      for package <- ["editor-a", "editor-b", "singleton-state", "lazy-editor"] do
        dir = Path.join(@fixture_dir, "node_modules/#{package}")
        File.mkdir_p!(dir)
        File.write!(Path.join(dir, "package.json"), JSON.encode!(%{"main" => "index.js"}))
      end

      for {package, export} <- [{"editor-a", "a"}, {"editor-b", "b"}] do
        File.write!(
          Path.join(@fixture_dir, "node_modules/#{package}/index.js"),
          "export { state as #{export} } from 'singleton-state';"
        )
      end

      singleton = Path.join(@fixture_dir, "node_modules/singleton-state/index.js")
      File.write!(singleton, "export const state = { value: 'initial-generation' };")

      File.write!(
        Path.join(@fixture_dir, "node_modules/lazy-editor/index.js"),
        "export { a as lazy } from 'editor-a';"
      )

      File.write!(
        Path.join(@fixture_dir, "src/app.ts"),
        "import './leaf-a'; import './leaf-b'; export { a } from 'editor-a';"
      )

      File.write!(Path.join(@fixture_dir, "src/leaf-a.ts"), "export { a } from 'editor-a';")
      File.write!(Path.join(@fixture_dir, "src/leaf-b.ts"), "export { b } from 'editor-b';")

      opts = [
        root: Path.join(@fixture_dir, "src"),
        prefix: "/assets",
        plugins: [{GenerationBarrier, owner: self()}]
      ]

      config = DuskmoonBundler.DevServer.init(opts)
      request = fn url -> conn(:get, url) |> DuskmoonBundler.DevServer.call(config) end
      entry = request.("/assets/app.ts")
      assert entry.status == 200
      assert [entry_vendor] = Regex.run(~r{/@vendor/editor-a\.js\?[^"'\s]+}, entry.resp_body)
      initial_query = URI.decode_query(URI.parse(entry_vendor).query)
      assert [leaf_a] = Regex.run(~r{/assets/leaf-a\.ts(?:\?[^"'\s]+)?}, entry.resp_body)
      assert [leaf_b] = Regex.run(~r{/assets/leaf-b\.ts(?:\?[^"'\s]+)?}, entry.resp_body)

      first = Task.async(fn -> request.(leaf_a) end)

      try do
        assert_receive {:compiling_generation, compiler}, 5_000
        File.mkdir_p!(Path.join(@fixture_dir, "node_modules/startup-installed"))
        File.write!(singleton, "export const state = { value: 'updated-generation' };")

        current_hash =
          Vendor.browser_hash(
            node_modules: config.node_modules,
            plugins: config.plugins
          )

        refute current_hash == initial_query["v"]

        second =
          Task.async(fn ->
            request.(leaf_b <> if(String.contains?(leaf_b, "?"), do: "&t=123", else: "?t=123"))
          end)

        second_response = Task.await(second, 10_000)
        send(compiler, :continue_generation)
        first_response = Task.await(first, 10_000)
        first_vendor = request.(entry_vendor)
        assert first_vendor.status == 200

        lazy_vendor = request.("/@vendor/lazy-editor.js?" <> URI.encode_query(initial_query))
        assert lazy_vendor.status == 200
        assert lazy_vendor.resp_body =~ entry_vendor
        refute lazy_vendor.resp_body =~ "updated-generation"

        for response <- [first_response, second_response] do
          assert response.status == 200

          assert [vendor_url] =
                   Regex.run(~r{/@vendor/editor-[ab]\.js\?[^"'\s]+}, response.resp_body)

          assert URI.decode_query(URI.parse(vendor_url).query) == initial_query
          vendor = request.(vendor_url)
          assert vendor.status == 200

          assert [[_, chunk]] =
                   Regex.scan(~r{from "\./(chunks/[^"']+\.js\?[^"']+)"}, vendor.resp_body)

          assert URI.decode_query(URI.parse(chunk).query) == initial_query
          chunk_response = request.("/@vendor/" <> chunk)
          assert chunk_response.status == 200
          assert chunk_response.resp_body =~ "initial-generation"
          refute chunk_response.resp_body =~ "updated-generation"
        end

        fresh = request.("/assets/app.ts")
        assert [fresh_vendor] = Regex.run(~r{/@vendor/editor-a\.js\?[^"'\s]+}, fresh.resp_body)
        refute fresh_vendor == entry_vendor
        fresh_response = request.(fresh_vendor)
        assert fresh_response.status == 200

        assert [[_, fresh_chunk]] =
                 Regex.scan(~r{from "\./(chunks/[^"']+\.js\?[^"']+)"}, fresh_response.resp_body)

        assert request.("/@vendor/" <> fresh_chunk).resp_body =~ "updated-generation"
        assert request.(entry_vendor).resp_body == first_vendor.resp_body
      after
        Task.shutdown(first, :brutal_kill)
      end
    end

    @tag :vendor_generation
    test "inherited generations require a lowercase eight-digit hash and the server token" do
      dir = Path.join(@fixture_dir, "node_modules/generation-vendor")
      File.mkdir_p!(dir)
      File.write!(Path.join(dir, "package.json"), JSON.encode!(%{"main" => "index.js"}))
      File.write!(Path.join(dir, "index.js"), "export const value = true;")
      File.write!(Path.join(@fixture_dir, "src/app.ts"), "import 'generation-vendor';")

      config = DuskmoonBundler.DevServer.init(root: Path.join(@fixture_dir, "src"))
      request = fn url -> conn(:get, url) |> DuskmoonBundler.DevServer.call(config) end
      first = request.("/assets/app.ts")
      assert [url] = Regex.run(~r{/@vendor/generation-vendor\.js\?[^"'\s]+}, first.resp_body)
      initial = URI.decode_query(URI.parse(url).query)
      File.mkdir_p!(Path.join(@fixture_dir, "node_modules/installed-during-startup"))
      fresh = request.("/assets/app.ts")

      assert [fresh_url] =
               Regex.run(~r{/@vendor/generation-vendor\.js\?[^"'\s]+}, fresh.resp_body)

      refute fresh_url == url

      trusted_query = %{
        "__duskmoon_vendor" => initial["v"],
        "__duskmoon_server" => initial["t"],
        "t" => "123"
      }

      inherited = request.("/assets/app.ts?" <> URI.encode_query(trusted_query))
      assert inherited.resp_body =~ url
      assert inherited.resp_body =~ ~r|createHotContext\("/assets/app\.ts"[,)]|

      for hash <- ["ABCDEF12", "1234567", "123456789", "0123456g", "01234567\n", ""] do
        query = Map.put(trusted_query, "__duskmoon_vendor", hash)
        response = request.("/assets/app.ts?" <> URI.encode_query(query))
        assert response.resp_body =~ fresh_url

        vendor_query = URI.encode_query(%{"v" => hash, "t" => initial["t"]})
        assert request.("/@vendor/generation-vendor.js?" <> vendor_query).status == 504
      end

      for token <- ["wrong-server", ""] do
        query = Map.put(trusted_query, "__duskmoon_server", token)
        assert request.("/assets/app.ts?" <> URI.encode_query(query)).resp_body =~ fresh_url
      end
    end

    test "local cycles reuse the original entry URL and keep distinct entry compilation contexts" do
      File.write!(
        Path.join(@fixture_dir, "src/app.ts"),
        "import './cycle'; export const app = true;"
      )

      File.write!(
        Path.join(@fixture_dir, "src/other.ts"),
        "import './cycle'; export const other = true;"
      )

      File.write!(
        Path.join(@fixture_dir, "src/cycle.ts"),
        "import { app } from './app'; import { other } from './other'; console.log(app, other);"
      )

      config = DuskmoonBundler.DevServer.init(root: Path.join(@fixture_dir, "src"))
      request = fn url -> conn(:get, url) |> DuskmoonBundler.DevServer.call(config) end
      original = "/assets/app.ts?custom&mode=first"
      entry = request.(original)
      assert entry.status == 200
      assert [cycle_url] = Regex.run(~r{/assets/cycle\.ts\?[^"'\s]+}, entry.resp_body)
      cycle = request.(cycle_url)
      assert cycle.status == 200
      assert cycle.resp_body =~ ~s|from "#{original}"|
      refute cycle.resp_body =~ ~r{from "/assets/app\.ts\?[^"']*__duskmoon_}

      other_entry = request.("/assets/other.ts")
      assert [other_cycle_url] = Regex.run(~r{/assets/cycle\.ts\?[^"'\s]+}, other_entry.resp_body)
      refute other_cycle_url == cycle_url
      other_cycle = request.(other_cycle_url)
      assert other_cycle.status == 200
      assert other_cycle.resp_body =~ ~s|from "/assets/other.ts"|
      assert other_cycle.resp_body =~ ~r{from "/assets/app\.ts\?[^"']*__duskmoon_}
      assert request.(cycle_url).resp_body == cycle.resp_body

      for invalid <- [
            "https://example.com/assets/app.ts",
            "//example.com/assets/app.ts",
            "/outside/app.ts",
            "/assets/../app.ts",
            "/assets/app.ts#fragment"
          ] do
        uri = URI.parse(cycle_url)
        query = uri.query |> URI.decode_query() |> Map.put("__duskmoon_entry", invalid)
        response = request.(URI.to_string(%{uri | query: URI.encode_query(query)}))
        refute response.resp_body =~ ~s|from "#{invalid}"|
      end
    end

    test "cached runtime requests remain responsive while optimizer locks are held" do
      packages = Enum.map(1..10, &"burst-vendor-#{&1}")

      for package <- packages do
        dir = Path.join(@fixture_dir, "node_modules/#{package}")
        File.mkdir_p!(dir)
        File.write!(Path.join(dir, "package.json"), JSON.encode!(%{"main" => "index.js"}))
        File.write!(Path.join(dir, "index.js"), "export const value = '#{package}';")
      end

      File.write!(
        Path.join(@fixture_dir, "src/app.ts"),
        Enum.map_join(packages, "\n", &"import '#{&1}';")
      )

      opts = [root: Path.join(@fixture_dir, "src"), prefix: "/assets"]
      config = DuskmoonBundler.DevServer.init(opts)

      for package <- packages do
        assert %{status: 200} =
                 conn(:get, "/@vendor/#{package}.js")
                 |> DuskmoonBundler.DevServer.call(config)
      end

      cache = Path.join(Mix.Project.build_path(), "duskmoon_bundler/vendor")

      resources =
        [
          {DuskmoonBundler.DevServer, :vendor_url_nonce},
          {DuskmoonBundler.JS.Vendor, cache}
        ] ++
          Enum.map(Path.wildcard(Path.join(cache, "dependencies/*")), fn dir ->
            {DuskmoonBundler.JS.Vendor, :dependency_revision, dir}
          end)

      for resource <- resources, do: :global.set_lock({resource, self()}, [node()])

      tasks =
        for n <- 0..15 do
          Task.async(fn ->
            package = Enum.at(packages, rem(n, 4))
            config = DuskmoonBundler.DevServer.init(opts)

            response =
              conn(:get, "/@vendor/#{package}.js") |> DuskmoonBundler.DevServer.call(config)

            {response.status, response.resp_body =~ package}
          end)
        end

      try do
        for {_task, result} <- Task.yield_many(tasks, 2_000) do
          assert result == {:ok, {200, true}}
        end
      after
        for resource <- resources, do: :global.del_lock({resource, self()}, [node()])
        for task <- tasks, do: Task.shutdown(task, :brutal_kill)
      end
    end

    test "configured entry and aliases reach vendors without scanning unrelated Bun tests" do
      package_dir = Path.join(@fixture_dir, "node_modules/entry-vendor")
      File.mkdir_p!(package_dir)

      File.write!(
        Path.join(package_dir, "package.json"),
        ~s({"name":"entry-vendor","main":"index.js","type":"module"})
      )

      File.write!(Path.join(package_dir, "index.js"), "export const value = 'reachable-entry';")
      File.write!(Path.join(@fixture_dir, "src/app.ts"), "import 'bun:test';")

      File.write!(
        Path.join(@fixture_dir, "src/unreferenced_test.js"),
        ~s(import { test } from "bun:test";)
      )

      File.write!(
        Path.join(@fixture_dir, "src/browser.ts"),
        "import { value } from '@/leaf'; console.log(value);"
      )

      File.write!(Path.join(@fixture_dir, "src/leaf.ts"), "export { value } from 'entry-vendor';")
      entry = Path.relative_to_cwd(Path.join(@fixture_dir, "src/browser.ts"))

      for prebundle <- [true, false] do
        File.rm_rf!(Path.join(Mix.Project.build_path(), "duskmoon_bundler/vendor"))

        config =
          DuskmoonBundler.DevServer.init(
            root: Path.join(@fixture_dir, "src"),
            entry: entry,
            aliases: %{"@" => Path.join(@fixture_dir, "src")},
            prefix: "/assets",
            vendor_prebundle: prebundle
          )

        app_conn = conn(:get, "/assets/browser.ts") |> DuskmoonBundler.DevServer.call(config)
        assert app_conn.status == 200
        assert app_conn.resp_body =~ "/assets/leaf.ts"

        vendor_conn =
          conn(:get, "/@vendor/entry-vendor.js") |> DuskmoonBundler.DevServer.call(config)

        assert vendor_conn.status == 200
        assert vendor_conn.resp_body =~ "reachable-entry"
      end
    end

    test "standalone root overrides discover the conventional app without unreferenced tests" do
      package_dir = Path.join(@fixture_dir, "node_modules/standalone-vendor")
      File.mkdir_p!(package_dir)

      File.write!(
        Path.join(package_dir, "package.json"),
        ~s({"name":"standalone-vendor","main":"index.js"})
      )

      File.write!(Path.join(package_dir, "index.js"), "export const value = 'standalone-entry';")
      File.write!(Path.join(@fixture_dir, "src/app.ts"), "import 'standalone-vendor';")

      File.write!(
        Path.join(@fixture_dir, "src/unreferenced_test.js"),
        ~s(import { test } from "bun:test";)
      )

      config =
        DuskmoonBundler.DevServer.init(
          root: Path.join(@fixture_dir, "src"),
          prefix: "/assets",
          vendor_prebundle: false
        )

      vendor_conn =
        conn(:get, "/@vendor/standalone-vendor.js") |> DuskmoonBundler.DevServer.call(config)

      assert vendor_conn.status == 200
      assert vendor_conn.resp_body =~ "standalone-entry"
    end

    test "startup logs name the dependency that failed prebundling" do
      File.write!(Path.join(@fixture_dir, "src/app.ts"), "import 'missing-startup-vendor';")

      log =
        capture_log(fn ->
          DuskmoonBundler.DevServer.init(
            root: Path.join(@fixture_dir, "src"),
            vendor_prebundle: true
          )
        end)

      assert log =~ "Vendor prebundle failed"
      assert log =~ "missing-startup-vendor"
    end

    test "serves shared optimized dependency chunks" do
      for package <- ["editor-a", "editor-b", "singleton-state"] do
        File.mkdir_p!(Path.join(@fixture_dir, "node_modules/#{package}"))

        File.write!(
          Path.join(@fixture_dir, "node_modules/#{package}/package.json"),
          Jason.encode!(%{"name" => package, "main" => "index.js"})
        )
      end

      File.write!(
        Path.join(@fixture_dir, "node_modules/editor-a/index.js"),
        "import { state } from 'singleton-state'; export const a = state;"
      )

      File.write!(
        Path.join(@fixture_dir, "node_modules/editor-b/index.js"),
        "import { state } from 'singleton-state'; export const b = state;"
      )

      File.write!(
        Path.join(@fixture_dir, "node_modules/singleton-state/index.js"),
        "export const state = { singleton: true };"
      )

      File.write!(
        Path.join(@fixture_dir, "src/app.ts"),
        "import { a } from 'editor-a'; import { b } from 'editor-b'; console.log(a, b);"
      )

      app_conn =
        call_dev_server("/assets/app.ts", node_modules: Path.join(@fixture_dir, "node_modules"))

      assert app_conn.status == 200

      assert [vendor_url] = Regex.run(~r(/@vendor/editor-a\.js\?v=[^"'\s]+), app_conn.resp_body)

      vendor_conn =
        call_dev_server(vendor_url, node_modules: Path.join(@fixture_dir, "node_modules"))

      assert vendor_conn.status == 200
      assert get_resp_header(vendor_conn, "cache-control") == ["no-cache"]

      assert [[_, chunk_path]] =
               Regex.scan(~r{from "\./(chunks/[^"']+\.js\?v=[^"']+)"}, vendor_conn.resp_body)

      assert URI.decode_query(URI.parse(chunk_path).query) ==
               URI.decode_query(URI.parse(vendor_url).query)

      chunk_conn =
        call_dev_server("/@vendor/#{chunk_path}",
          node_modules: Path.join(@fixture_dir, "node_modules")
        )

      assert chunk_conn.status == 200
      assert get_resp_header(chunk_conn, "cache-control") == ["no-cache"]
      assert chunk_conn.resp_body =~ "singleton"
    end

    test "rejects stale optimized dependency browser hashes" do
      node_modules = Path.join(@fixture_dir, "node_modules/fake-lib")
      File.mkdir_p!(node_modules)

      File.write!(
        Path.join(node_modules, "package.json"),
        Jason.encode!(%{"name" => "fake-lib", "main" => "index.js"})
      )

      File.write!(Path.join(node_modules, "index.js"), "export const value = 'fake'")

      File.write!(
        Path.join(@fixture_dir, "src/app.ts"),
        "import { value } from 'fake-lib'\nconsole.log(value)"
      )

      app_conn = call_dev_server("/assets/app.ts")
      assert app_conn.status == 200
      assert [vendor_url] = Regex.run(~r(/@vendor/fake-lib\.js\?v=[a-f0-9]+), app_conn.resp_body)

      current_conn = call_dev_server(vendor_url)
      assert current_conn.status == 200

      stale_conn = call_dev_server("/@vendor/fake-lib.js?v=00000000")
      assert stale_conn.status == 504
      assert stale_conn.resp_body =~ "outdated optimized dependency"
    end

    test "refreshes vendor URLs when dependencies change without restarting" do
      node_modules = Path.join(@fixture_dir, "node_modules/fake-lib")
      File.mkdir_p!(node_modules)

      File.write!(
        Path.join(node_modules, "package.json"),
        Jason.encode!(%{"name" => "fake-lib", "main" => "index.js"})
      )

      File.write!(Path.join(node_modules, "index.js"), "export const value = 'fake'")
      File.write!(Path.join(@fixture_dir, "bun.lock"), "version-a")

      File.write!(
        Path.join(@fixture_dir, "src/app.ts"),
        "import { value } from 'fake-lib'\nconsole.log(value)"
      )

      config =
        DuskmoonBundler.DevServer.init(root: Path.join(@fixture_dir, "src"), prefix: "/assets")

      first_conn = conn(:get, "/assets/app.ts") |> DuskmoonBundler.DevServer.call(config)
      assert first_conn.status == 200

      assert [first_url] =
               Regex.run(
                 ~r{/@vendor/fake-lib\.js\?v=[a-f0-9]+(?:&t=[^"']+)?},
                 first_conn.resp_body
               )

      File.write!(Path.join(@fixture_dir, "bun.lock"), "version-b")

      second_conn = conn(:get, "/assets/app.ts") |> DuskmoonBundler.DevServer.call(config)
      assert second_conn.status == 200

      assert [second_url] =
               Regex.run(
                 ~r{/@vendor/fake-lib\.js\?v=[a-f0-9]+(?:&t=[^"']+)?},
                 second_conn.resp_body
               )

      refute second_url == first_url

      same_server_conn = conn(:get, first_url) |> DuskmoonBundler.DevServer.call(config)
      assert same_server_conn.status == 200

      stale_conn =
        first_url
        |> String.replace(~r/&t=[^&]+/, "&t=stale")
        |> then(&conn(:get, &1))
        |> DuskmoonBundler.DevServer.call(config)

      assert stale_conn.status == 504

      current_conn = conn(:get, second_url) |> DuskmoonBundler.DevServer.call(config)
      assert current_conn.status == 200
    end
  end

  describe "TypeScript files" do
    test "does not allow source path traversal" do
      File.write!(Path.join(@fixture_dir, "secret.ts"), "export const secret = true")

      conn = call_dev_server("/assets/../secret.ts")

      assert conn.status == nil
    end

    test "does not allow sibling-root prefix traversal" do
      sibling = Path.join(@fixture_dir, "src-other")
      File.mkdir_p!(sibling)
      File.write!(Path.join(sibling, "secret.ts"), "export const secret = true")

      conn = call_dev_server("/assets/../src-other/secret.ts")

      assert conn.status == nil
    end

    test "serves compiled TypeScript" do
      conn = call_dev_server("/assets/app.ts")
      assert conn.status == 200
      assert conn.resp_body =~ "const x = 42"
      assert get_resp_header(conn, "content-type") |> hd() =~ "javascript"
    end

    test "includes inline sourcemap" do
      conn = call_dev_server("/assets/app.ts")
      assert conn.resp_body =~ "sourceMappingURL=data:application/json;base64,"
    end
  end

  describe "Vue SFCs" do
    test "serves compiled Vue SFC" do
      conn = call_dev_server("/assets/App.vue")
      assert conn.status == 200
      assert conn.resp_body =~ "msg"
    end

    test "serves Vue SFCs with JavaScript postprocess transforms applied" do
      File.mkdir_p!(Path.join(@fixture_dir, "src/pages"))
      File.write!(Path.join(@fixture_dir, "src/pages/home.ts"), "export const page = 'home'")

      File.write!(Path.join(@fixture_dir, "src/WithMeta.vue"), """
      <script setup lang="ts">
      const pages = import.meta.glob('./pages/*.ts', { eager: true })
      const mode = import.meta.env.MODE
      </script>
      <template><p>{{ mode }}</p></template>
      """)

      conn = call_dev_server("/assets/WithMeta.vue")
      assert conn.status == 200
      refute conn.resp_body =~ "import.meta.glob"
      assert conn.resp_body =~ "/assets/pages/home.ts"
      assert conn.resp_body =~ ~s("MODE": "development")
      assert conn.resp_body =~ "import.meta.env.MODE"
    end
  end

  describe "CSS files" do
    test "serves CSS with correct content type" do
      conn = call_dev_server("/assets/style.css")
      assert conn.status == 200
      assert conn.resp_body =~ "color"
      assert get_resp_header(conn, "content-type") |> hd() =~ "text/css"
    end

    test "serves CSS imports as JavaScript modules" do
      conn = call_dev_server("/assets/style.css?import")
      assert conn.status == 200
      assert conn.resp_body =~ "__duskmoon_bundler_updateStyle"
      assert conn.resp_body =~ "color"
      assert get_resp_header(conn, "content-type") |> hd() =~ "javascript"
    end

    test "serves CSS import requests with cache-busting params as JavaScript modules" do
      conn = call_dev_server("/assets/style.css?import&t=123")
      assert conn.status == 200
      assert conn.resp_body =~ "__duskmoon_bundler_updateStyle"
      assert get_resp_header(conn, "content-type") |> hd() =~ "javascript"
    end

    test "rewrites CSS import module asset URLs to dev-server URLs" do
      File.mkdir_p!(Path.join(@fixture_dir, "src/images"))
      File.write!(Path.join(@fixture_dir, "src/images/logo.svg"), "<svg></svg>")

      File.write!(
        Path.join(@fixture_dir, "src/style.css"),
        ".logo { background: url('./images/logo.svg?v=1') }"
      )

      conn = call_dev_server("/assets/style.css?import")

      assert conn.status == 200
      assert conn.resp_body =~ "/assets/images/logo.svg?v=1"
      refute conn.resp_body =~ "./images/logo.svg"
    end

    test "rewrites direct CSS asset URLs to dev-server URLs" do
      File.mkdir_p!(Path.join(@fixture_dir, "src/images"))
      File.write!(Path.join(@fixture_dir, "src/images/logo.svg"), "<svg></svg>")

      File.write!(
        Path.join(@fixture_dir, "src/style.css"),
        ".logo { background: url('./images/logo.svg') }"
      )

      conn = call_dev_server("/assets/style.css")

      assert conn.status == 200
      assert conn.resp_body =~ "/assets/images/logo.svg"
      refute conn.resp_body =~ "./images/logo.svg"
      assert get_resp_header(conn, "content-type") |> hd() =~ "text/css"
    end

    test "serves raw CSS and CSS import modules from separate cache entries" do
      import_conn = call_dev_server("/assets/style.css?import")
      raw_conn = call_dev_server("/assets/style.css")

      assert import_conn.resp_body =~ "__duskmoon_bundler_updateStyle"
      assert get_resp_header(import_conn, "content-type") |> hd() =~ "javascript"

      assert raw_conn.resp_body =~ "color: red"
      refute raw_conn.resp_body =~ "__duskmoon_bundler_updateStyle"
      assert get_resp_header(raw_conn, "content-type") |> hd() =~ "text/css"
    end

    test "serves CSS modules imported from JavaScript with styles and exports" do
      File.write!(Path.join(@fixture_dir, "src/logo.svg"), "<svg></svg>")

      File.write!(
        Path.join(@fixture_dir, "src/button.module.css"),
        ".btn { color: red; background: url('./logo.svg') }"
      )

      conn = call_dev_server("/assets/button.module.css?import")
      assert conn.status == 200
      assert conn.resp_body =~ "__duskmoon_bundler_updateStyle"
      assert conn.resp_body =~ "color: red"
      assert conn.resp_body =~ "/assets/logo.svg"
      assert conn.resp_body =~ "export default"
      assert get_resp_header(conn, "content-type") |> hd() =~ "javascript"
    end

    test "serves CSS modules as JavaScript even without import query" do
      File.write!(Path.join(@fixture_dir, "src/button.module.css"), ".btn { color: red }")

      conn = call_dev_server("/assets/button.module.css")
      assert conn.status == 200
      assert conn.resp_body =~ "__duskmoon_bundler_updateStyle"
      assert conn.resp_body =~ "export default"
      assert get_resp_header(conn, "content-type") |> hd() =~ "javascript"
    end
  end

  describe "caching" do
    test "records served modules in HMR module graph" do
      File.write!(Path.join(@fixture_dir, "src/dep.ts"), "export const dep = 1")

      File.write!(
        Path.join(@fixture_dir, "src/app.ts"),
        "import { dep } from './dep'\nconsole.log(dep)"
      )

      call_dev_server("/assets/app.ts")
      call_dev_server("/assets/dep.ts")

      node = ModuleGraph.get_by_url("/assets/app.ts")
      dep = ModuleGraph.get_by_url("/assets/dep.ts")

      assert node.file == Path.join(@fixture_dir, "src/app.ts")
      assert node.type == :js
      assert MapSet.member?(node.imports, "/assets/dep.ts")
      assert MapSet.member?(dep.importers, "/assets/app.ts")
    end

    test "records CSS import query variants separately in HMR module graph" do
      call_dev_server("/assets/style.css")
      call_dev_server("/assets/style.css?import")

      nodes =
        ModuleGraph.get_by_file(Path.join(@fixture_dir, "src/style.css"))

      assert Enum.map(nodes, & &1.url) |> Enum.sort() == [
               "/assets/style.css",
               "/assets/style.css?import"
             ]
    end

    test "serves from cache on second request" do
      call_dev_server("/assets/app.ts")
      conn = call_dev_server("/assets/app.ts")
      assert conn.status == 200
      assert conn.resp_body =~ "const x = 42"
    end

    test "watcher invalidation does not replace dev-server cache" do
      source_dir = Path.join(@fixture_dir, "src")
      app_path = Path.join(source_dir, "app.ts")

      File.write!(app_path, """
      import "phoenix_html"
      console.log(import.meta.env.DEV, "before")
      """)

      File.touch!(app_path, {{2026, 1, 1}, {0, 0, 0}})

      conn = call_dev_server("/assets/app.ts")

      assert conn.status == 200
      assert conn.resp_body =~ "before"
      assert conn.resp_body =~ "createHotContext"
      assert conn.resp_body =~ "/@vendor/phoenix_html.js"
      refute conn.resp_body =~ ~s(import "phoenix_html")

      File.write!(app_path, """
      import "phoenix_html"
      console.log(import.meta.env.DEV, "after")
      """)

      File.touch!(app_path, {{2026, 1, 1}, {0, 0, 1}})

      watcher =
        start_supervised!(
          {DuskmoonBundler.Watcher, root: source_dir, name: :test_dev_server_watcher_cache}
        )

      send(watcher, {:rebuild, app_path})
      _ = :sys.get_state(watcher)

      conn = call_dev_server("/assets/app.ts")

      assert conn.status == 200
      assert conn.resp_body =~ "after"
      assert conn.resp_body =~ "createHotContext"
      assert conn.resp_body =~ "/@vendor/phoenix_html.js"
      refute conn.resp_body =~ ~s(import "phoenix_html")
    end

    test "watcher compares changed files against previous cached hashes" do
      source_dir = Path.join(@fixture_dir, "src")
      vue_path = Path.join(source_dir, "App.vue")
      Registry.register(DuskmoonBundler.HMR.Registry, :clients, nil)

      File.write!(vue_path, """
      <template><div>{{ msg }}</div></template>
      <script setup>const msg = 'hi'</script>
      <style>.foo { color: red }</style>
      """)

      File.touch!(vue_path, {{2026, 1, 1}, {0, 0, 0}})

      conn = call_dev_server("/assets/App.vue")
      assert conn.status == 200

      File.write!(vue_path, """
      <template><div>{{ msg }}</div></template>
      <script setup>const msg = 'hi'</script>
      <style>.foo { color: green }</style>
      """)

      File.touch!(vue_path, {{2026, 1, 1}, {0, 0, 1}})

      watcher =
        start_supervised!(
          {DuskmoonBundler.Watcher, root: source_dir, name: :test_hmr_cached_hashes}
        )

      send(watcher, {:rebuild, vue_path})

      assert_receive {:duskmoon_bundler_hmr, :update, %{path: "App.vue", changes: [:style]}}, 1000
    end

    test "watcher invalidation evicts CSS import cache" do
      source_dir = Path.join(@fixture_dir, "src")
      css_path = Path.join(source_dir, "style.css")

      File.write!(css_path, ".foo { color: red }")
      File.touch!(css_path, {{2026, 1, 1}, {0, 0, 0}})

      conn = call_dev_server("/assets/style.css?import")
      assert conn.status == 200
      assert conn.resp_body =~ "red"
      assert conn.resp_body =~ "__duskmoon_bundler_updateStyle"

      File.write!(css_path, ".foo { color: green }")
      File.touch!(css_path, {{2026, 1, 1}, {0, 0, 1}})

      watcher =
        start_supervised!(
          {DuskmoonBundler.Watcher, root: source_dir, name: :test_css_import_cache}
        )

      send(watcher, {:rebuild, css_path})
      _ = :sys.get_state(watcher)

      conn = call_dev_server("/assets/style.css?import")
      assert conn.status == 200
      assert conn.resp_body =~ "green"
      refute conn.resp_body =~ "red"
    end

    test "watcher invalidation evicts cache even for never-served files" do
      source_dir = Path.join(@fixture_dir, "src")
      app_path = Path.join(source_dir, "app.ts")

      File.write!(app_path, "export const x = 1")
      File.touch!(app_path, {{2026, 1, 1}, {0, 0, 0}})

      watcher =
        start_supervised!({DuskmoonBundler.Watcher, root: source_dir, name: :test_never_served})

      send(watcher, {:rebuild, app_path})
      _ = :sys.get_state(watcher)

      conn = call_dev_server("/assets/app.ts")
      assert conn.status == 200
      assert conn.resp_body =~ "createHotContext"
    end

    test "compilation error does not serve stale cache" do
      source_dir = Path.join(@fixture_dir, "src")
      app_path = Path.join(source_dir, "app.ts")

      File.write!(app_path, "export const x = 1")
      File.touch!(app_path, {{2026, 1, 1}, {0, 0, 0}})

      conn = call_dev_server("/assets/app.ts")
      assert conn.status == 200
      assert conn.resp_body =~ "const x = 1"

      File.write!(app_path, "const = ;")
      File.touch!(app_path, {{2026, 1, 1}, {0, 0, 1}})

      watcher =
        start_supervised!({DuskmoonBundler.Watcher, root: source_dir, name: :test_compile_error})

      send(watcher, {:rebuild, app_path})
      _ = :sys.get_state(watcher)

      conn = call_dev_server("/assets/app.ts")
      assert conn.status == 200
      assert conn.resp_body =~ "[DuskmoonBundler] Compilation error"
      refute conn.resp_body =~ "const x = 1"
    end
  end

  describe "non-matching paths" do
    test "passes through non-matching prefix" do
      conn = call_dev_server("/other/app.ts")
      refute conn.halted
    end

    test "serves static assets with correct MIME type" do
      File.write!(Path.join(@fixture_dir, "src/image.png"), "binary")
      conn = call_dev_server("/assets/image.png")
      assert conn.status == 200
      assert get_resp_header(conn, "content-type") |> hd() =~ "image/png"
    end

    test "serves asset imports as JavaScript modules" do
      File.write!(Path.join(@fixture_dir, "src/image.png"), "binary")
      conn = call_dev_server("/assets/image.png?import")
      assert conn.status == 200
      assert conn.resp_body =~ ~s(export default "data:image/png;base64,)
      assert get_resp_header(conn, "content-type") |> hd() =~ "javascript"
    end

    test "serves raw asset query as a JavaScript string module" do
      File.write!(Path.join(@fixture_dir, "src/data.txt"), "hello\nworld")
      conn = call_dev_server("/assets/data.txt?raw")
      assert conn.status == 200
      assert conn.resp_body == ~s(export default "hello\\nworld";\n)
      assert get_resp_header(conn, "content-type") |> hd() =~ "javascript"
    end

    test "serves URL asset query as a JavaScript URL module" do
      File.write!(Path.join(@fixture_dir, "src/image.png"), "binary")
      conn = call_dev_server("/assets/image.png?url")
      assert conn.status == 200
      assert conn.resp_body == ~s(export default "/assets/image.png";\n)
      assert get_resp_header(conn, "content-type") |> hd() =~ "javascript"
    end

    test "serves asset script fetches as JavaScript modules" do
      File.write!(Path.join(@fixture_dir, "src/icon.svg"), "<svg></svg>")

      opts =
        DuskmoonBundler.DevServer.init(root: Path.join(@fixture_dir, "src"), prefix: "/assets")

      conn =
        conn(:get, "/assets/icon.svg")
        |> put_req_header("sec-fetch-dest", "script")
        |> DuskmoonBundler.DevServer.call(opts)

      assert conn.status == 200
      assert conn.resp_body =~ ~s(export default "data:image/svg+xml;base64,)
      assert get_resp_header(conn, "content-type") |> hd() =~ "javascript"
    end

    test "serves large asset imports with their dev URL" do
      File.mkdir_p!(Path.join(@fixture_dir, "src/images"))
      File.write!(Path.join(@fixture_dir, "src/images/image.png"), String.duplicate("x", 4097))
      conn = call_dev_server("/assets/images/image.png?import")
      assert conn.status == 200
      assert conn.resp_body == ~s(export default "/assets/images/image.png";\n)
      assert get_resp_header(conn, "content-type") |> hd() =~ "javascript"
    end

    test "passes through unknown extensions" do
      File.write!(Path.join(@fixture_dir, "src/data.xyz"), "binary")
      conn = call_dev_server("/assets/data.xyz")
      refute conn.halted
    end

    test "passes through missing files" do
      conn = call_dev_server("/assets/missing.ts")
      refute conn.halted
    end
  end

  describe "HTML client injection" do
    test "loads the HMR client independently of the application module graph" do
      conn =
        call_dev_server("/")
        |> put_resp_content_type("text/html")
        |> put_resp_header("content-length", "42")
        |> put_resp_header("etag", "old-html")
        |> send_resp(200, ["<html><head></head>", "<body></body></html>"])

      assert conn.resp_body =~
               ~s(</html><script type="module" async src="/@duskmoon_bundler/client.js"></script>)

      assert get_resp_header(conn, "content-length") == []
      assert get_resp_header(conn, "etag") == []

      # Calling the plug twice must still append just one client script.
      config = DuskmoonBundler.DevServer.init(root: Path.join(@fixture_dir, "src"))

      repeated =
        call_dev_server("/")
        |> DuskmoonBundler.DevServer.call(config)
        |> put_resp_content_type("text/html")
        |> send_resp(200, "<html><head></head><body></body></html>")

      assert repeated.resp_body == conn.resp_body
    end

    test "leaves non-HTML, encoded, streamed, file and HEAD responses untouched" do
      for {type, encoding, body} <- [
            {"application/json", nil, ~s({"ok":true})},
            {"text/html", "gzip", :zlib.gzip("<html></html>")}
          ] do
        conn = call_dev_server("/") |> put_resp_content_type(type)
        conn = if encoding, do: put_resp_header(conn, "content-encoding", encoding), else: conn
        assert send_resp(conn, 200, body).resp_body == body
      end

      config = DuskmoonBundler.DevServer.init(root: Path.join(@fixture_dir, "src"))

      head =
        conn(:head, "/")
        |> DuskmoonBundler.DevServer.call(config)
        |> put_resp_content_type("text/html")
        |> put_resp_header("etag", "original-html")
        |> send_resp(200, "<html></html>")

      assert head.resp_body == ""
      assert get_resp_header(head, "etag") == ["original-html"]

      streamed = call_dev_server("/") |> put_resp_content_type("text/html") |> send_chunked(200)
      assert {:ok, _} = chunk(streamed, "<html></html>")

      path = Path.join(@fixture_dir, "index.html")
      File.write!(path, "<html></html>")
      file = call_dev_server("/") |> put_resp_content_type("text/html") |> send_file(200, path)
      assert file.resp_body == "<html></html>"
    end
  end

  describe "error handling" do
    # Browsers never execute a module script served with a non-2xx status, so
    # the overlay module must be a successful response that throws afterwards.
    test "returns an executable error overlay module for invalid source" do
      File.write!(Path.join(@fixture_dir, "src/bad.ts"), "const = ;")
      conn = call_dev_server("/assets/bad.ts")
      assert conn.status == 200
      assert get_resp_header(conn, "content-type") |> hd() =~ "javascript"
      assert get_resp_header(conn, "cache-control") |> hd() =~ "no-store"
      assert conn.resp_body =~ "[DuskmoonBundler] Compilation error"
      assert conn.resp_body =~ "renderErrorOverlay("
      assert conn.resp_body =~ ~r/renderErrorOverlay\(.*\n\s*throw new Error\(/s
      assert {:ok, _ast} = OXC.parse(conn.resp_body, "overlay.js")
    end
  end

  describe "import rewriting" do
    test "rewrites relative imports to absolute paths" do
      File.write!(Path.join(@fixture_dir, "src/utils.ts"), "export const y = 1")

      File.write!(Path.join(@fixture_dir, "src/entry.ts"), """
      import { y } from './utils'
      console.log(y)
      """)

      conn = call_dev_server("/assets/entry.ts")
      assert conn.status == 200
      assert conn.resp_body =~ "/assets/utils.ts"
      refute conn.resp_body =~ "'./utils'"
    end

    test "rewrites CSS imports to import-mode URLs" do
      File.write!(Path.join(@fixture_dir, "src/entry.ts"), "import './style.css'")

      conn = call_dev_server("/assets/entry.ts")
      assert conn.status == 200
      assert conn.resp_body =~ "/assets/style.css?import"
      refute conn.resp_body =~ "'./style.css'"
    end

    test "rewrites asset imports to import-mode URLs" do
      File.write!(Path.join(@fixture_dir, "src/logo.svg"), "<svg></svg>")

      File.write!(
        Path.join(@fixture_dir, "src/entry.ts"),
        "import logo from './logo.svg'\nconsole.log(logo)"
      )

      conn = call_dev_server("/assets/entry.ts")
      assert conn.status == 200
      assert conn.resp_body =~ "/assets/logo.svg?import"
      refute conn.resp_body =~ "'./logo.svg'"
    end

    test "preserves asset import query modes while rewriting" do
      File.write!(Path.join(@fixture_dir, "src/logo.svg"), "<svg></svg>")

      File.write!(
        Path.join(@fixture_dir, "src/entry.ts"),
        "import logo from './logo.svg?raw'\nconsole.log(logo)"
      )

      conn = call_dev_server("/assets/entry.ts")
      assert conn.status == 200
      assert conn.resp_body =~ "/assets/logo.svg?raw"
      refute conn.resp_body =~ "/assets/logo.svg?import"
    end

    test "rewrites nested asset imports to import-mode URLs" do
      File.mkdir_p!(Path.join(@fixture_dir, "src/images"))
      File.write!(Path.join(@fixture_dir, "src/images/logo.svg"), "<svg></svg>")

      File.write!(
        Path.join(@fixture_dir, "src/entry.ts"),
        "import logo from './images/logo.svg'\nconsole.log(logo)"
      )

      conn = call_dev_server("/assets/entry.ts")
      assert conn.status == 200
      assert conn.resp_body =~ "/assets/images/logo.svg?import"
      refute conn.resp_body =~ "'./images/logo.svg'"
    end

    test "rewrites bare imports to vendor URLs" do
      File.write!(Path.join(@fixture_dir, "src/vue_app.ts"), """
      import { ref } from 'vue'
      ref(0)
      """)

      conn = call_dev_server("/assets/vue_app.ts")
      assert conn.status == 200
      assert conn.resp_body =~ "/@vendor/vue.js"
      refute conn.resp_body =~ "'vue'"
    end
  end

  describe "HMR preamble" do
    test "injects import.meta.hot into JS modules" do
      conn = call_dev_server("/assets/app.ts")
      assert conn.resp_body =~ "import.meta.hot"
      assert conn.resp_body =~ "createHotContext"
    end

    test "does not inject HMR preamble into CSS" do
      conn = call_dev_server("/assets/style.css")
      refute conn.resp_body =~ "import.meta.hot"
    end
  end

  describe "vendor request validation" do
    test "rejects chunk path traversal out of the vendor cache" do
      secret = Path.join(@fixture_dir, "secret.js")
      File.write!(secret, "export const secret = 'TOPSECRET'")

      ups = List.duplicate("..", 32)
      target = secret |> String.trim_leading("/") |> String.trim_trailing(".js")

      encoded =
        ["chunks" | ups]
        |> Enum.join("/")
        |> Path.join(target)
        |> Vendor.encode_specifier()

      for path <- [
            "/@vendor/#{encoded}.js",
            "/@vendor/chunks/#{Enum.join(ups, "/")}/#{target}.js"
          ] do
        conn = call_dev_server(path)
        assert conn.status == 404
        refute conn.resp_body =~ "TOPSECRET"
      end
    end

    test "does not bundle project files through non-package specifiers" do
      File.mkdir_p!(Path.join(@fixture_dir, "node_modules"))
      File.mkdir_p!(Path.join(@fixture_dir, "lib"))
      File.write!(Path.join(@fixture_dir, "lib/secret.js"), "export const s = 'TOPSECRET'")

      for specifier <- ["..__slash__lib__slash__secret", "..__slash__..__slash__lib", "."] do
        conn =
          call_dev_server("/@vendor/#{specifier}.js",
            node_modules: Path.join(@fixture_dir, "node_modules")
          )

        assert conn.status == 404
        refute conn.resp_body =~ "TOPSECRET"
      end
    end
  end

  describe "compiled module cache" do
    test "same-second, same-size edits are not served stale" do
      path = Path.join(@fixture_dir, "src/same_second.ts")
      mtime = {{2030, 1, 1}, {0, 0, 0}}

      File.write!(path, "export const v = 'aaa'")
      File.touch!(path, mtime)
      assert call_dev_server("/assets/same_second.ts").resp_body =~ "aaa"

      File.write!(path, "export const v = 'bbb'")
      File.touch!(path, mtime)
      conn = call_dev_server("/assets/same_second.ts")
      assert conn.resp_body =~ "bbb"
      refute conn.resp_body =~ "aaa"
    end
  end

  describe "vendor specifiers ending in .js" do
    test "serves packages whose name ends in .js" do
      package = Path.join(@fixture_dir, "node_modules/highlight.js")
      File.mkdir_p!(package)

      File.write!(
        Path.join(package, "package.json"),
        Jason.encode!(%{"name" => "highlight.js", "main" => "index.js"})
      )

      File.write!(Path.join(package, "index.js"), "export const value = 'highlighted'")

      conn = call_dev_server("/@vendor/highlight.js.js")

      assert conn.status == 200
      assert conn.resp_body =~ "highlighted"
    end
  end

  describe "CSS @import partials" do
    test "an edited partial is reflected after watcher invalidation" do
      source_dir = Path.join(@fixture_dir, "src")
      entry = Path.join(source_dir, "entry.css")
      partial = Path.join(source_dir, "buttons.css")

      File.write!(entry, ~s|@import "./buttons.css";\n.entry { color: blue }|)
      File.write!(partial, ".btn { color: red }")

      conn = call_dev_server("/assets/entry.css")
      assert conn.status == 200
      # The CSS compile path inlines @import-ed partials.
      assert conn.resp_body =~ "red"
      refute conn.resp_body =~ "@import"
      assert call_dev_server("/assets/entry.css?import").resp_body =~ "red"

      File.write!(partial, ".btn { color: green }")

      watcher =
        start_supervised!(
          {DuskmoonBundler.Watcher, root: source_dir, name: :test_css_partial_cache}
        )

      send(watcher, {:rebuild, partial})
      _ = :sys.get_state(watcher)

      for path <- ["/assets/entry.css", "/assets/entry.css?import"] do
        conn = call_dev_server(path)
        assert conn.status == 200
        assert conn.resp_body =~ "green"
        refute conn.resp_body =~ "red"
      end
    end
  end

  describe "request origin checks" do
    defp post_console(headers, opts \\ [], body \\ nil) do
      init_opts =
        Keyword.merge([root: Path.join(@fixture_dir, "src"), prefix: "/assets"], opts)

      body =
        body || Jason.encode!(%{"level" => "error", "source" => "", "args" => ["origin-probe"]})

      headers
      |> Enum.reduce(conn(:post, "/@duskmoon_bundler/console", body), fn {key, value}, conn ->
        put_req_header(conn, key, value)
      end)
      |> DuskmoonBundler.DevServer.call(DuskmoonBundler.DevServer.init(init_opts))
    end

    test "console endpoint accepts requests without an Origin header" do
      log = capture_log(fn -> assert post_console([]).status == 204 end)
      assert log =~ "origin-probe"
    end

    test "console endpoint accepts a same-host Origin" do
      log =
        capture_log(fn ->
          assert post_console([{"origin", "http://www.example.com:4000"}]).status == 204
        end)

      assert log =~ "origin-probe"
    end

    test "console endpoint rejects a cross-site Origin" do
      log =
        capture_log(fn ->
          conn = post_console([{"origin", "http://evil.example"}])
          assert conn.status == 403
          assert conn.halted
        end)

      refute log =~ "origin-probe"
    end

    test "console endpoint accepts configured allowed origins" do
      for allowed <- ["http://app.test:4001", "app.test"] do
        log =
          capture_log(fn ->
            conn = post_console([{"origin", "http://app.test:4001"}], allowed_origins: [allowed])
            assert conn.status == 204
          end)

        assert log =~ "origin-probe"
      end

      capture_log(fn ->
        conn =
          post_console([{"origin", "http://other.test"}], allowed_origins: ["http://app.test"])

        assert conn.status == 403
      end)
    end

    test "console endpoint rejects oversized bodies" do
      body = String.duplicate("x", 1_100_000)
      conn = post_console([], [], body)
      assert conn.status == 413
      assert conn.halted
    end

    test "websocket upgrade rejects a cross-site Origin" do
      config =
        DuskmoonBundler.DevServer.init(root: Path.join(@fixture_dir, "src"), prefix: "/assets")

      conn =
        conn(:get, "/@duskmoon_bundler/ws")
        |> put_req_header("origin", "http://evil.example")
        |> DuskmoonBundler.DevServer.call(config)

      assert conn.status == 403
      assert conn.halted
    end
  end

  describe "percent-encoded request paths" do
    test "serves source files whose names need percent-encoding" do
      File.write!(Path.join(@fixture_dir, "src/my file.ts"), "export const spaced = 1")
      File.write!(Path.join(@fixture_dir, "src/中文.ts"), "export const cjk = 1")

      conn = call_dev_server("/assets/my%20file.ts")
      assert conn.status == 200
      assert conn.resp_body =~ "spaced"

      conn = call_dev_server("/assets/" <> URI.encode("中文.ts"))
      assert conn.status == 200
      assert conn.resp_body =~ "cjk"
    end

    test "does not allow percent-encoded path traversal" do
      File.write!(Path.join(@fixture_dir, "secret.ts"), "export const secret = 'TOPSECRET'")

      for path <- ["/assets/%2e%2e/secret.ts", "/assets/..%2fsecret.ts"] do
        conn = call_dev_server(path)
        assert conn.status == nil
        refute conn.halted
      end
    end

    test "passes through malformed escapes" do
      for path <- ["/assets/%zz.ts", "/assets/app%00.ts", "/assets/%E4%B8.ts", "/assets/%"] do
        conn = call_dev_server(path)
        refute conn.halted
      end
    end
  end

  describe "module graph import normalisation" do
    test "links value-less query variants to their served module" do
      File.write!(Path.join(@fixture_dir, "src/entry.ts"), "import './style.css'")

      call_dev_server("/assets/entry.ts")
      call_dev_server("/assets/style.css?import")

      entry = ModuleGraph.get_by_url("/assets/entry.ts")
      style = ModuleGraph.get_by_url("/assets/style.css?import")

      assert MapSet.member?(entry.imports, "/assets/style.css?import")
      assert MapSet.member?(style.importers, "/assets/entry.ts")
    end

    test "records self-accepting TypeScript modules with type annotations" do
      File.write!(Path.join(@fixture_dir, "src/typed.ts"), """
      export const count: number = 1
      export function double(value: number): number { return value * 2 }
      if (import.meta.hot) import.meta.hot.accept()
      """)

      assert call_dev_server("/assets/typed.ts").status == 200
      assert ModuleGraph.get_by_url("/assets/typed.ts").self_accepting
    end
  end
end
