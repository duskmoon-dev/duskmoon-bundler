Mix.start()
{:ok, _} = Application.ensure_all_started(:plug)

# Load the umbrella inside a separate project, as Mix.Project.in_project/4
# can do. The umbrella owns its build even when another project is on the stack.
defmodule VendorProbe.Outer do
  use Mix.Project
  def project, do: [app: :outer, version: "0.1.0"]
end

File.write!(
  "mix.exs",
  """
  defmodule VendorProbe.Umbrella do
    use Mix.Project
    def project, do: [apps_path: "apps", version: "0.1.0"]
  end
  """,
  [:exclusive]
)

import ExUnit.Assertions
alias DuskmoonBundler.{DevServer, JS.Vendor}

Mix.Project.in_project(:umbrella, ".", [app: nil], fn _ ->
  root = File.cwd!()
  child = Path.join(root, "apps/example")
  assets = Path.join(root, "assets")
  entry = Path.join(assets, "app.js")
  File.mkdir_p!(child)
  File.mkdir_p!(assets)
  File.write!(entry, "export default true")
  File.write!("bun.lock", "umbrella")
  File.write!(Path.join(child, "bun.lock"), "child")

  # Run requests after Mix changes cwd but before it pushes the child project.
  File.write!(Path.join(child, "mix.exs"), """
  Process.get(:check_vendor).()
  defmodule VendorProbe.Child do
    use Mix.Project
    def project, do: [app: :example, version: "0.1.0", build_path: "../../_build"]
  end
  """)

  build = Mix.Project.build_path()
  chunk = "duskmoon_bundler/vendor/chunks/example-HASH.js"
  fixture = Path.join(build, chunk)
  File.mkdir_p!(Path.dirname(fixture))
  File.write!(fixture, "export const example=1;")
  opts = [root: assets, entry: entry, vendor_prebundle: false]
  config = DevServer.init(opts)
  Vendor.create_table()
  assert {:ok, _} = Vendor.prebundle_once(opts)
  vendor_opts = Keyword.put(opts, :browser_token, config.vendor_url_token)
  snapshot = Vendor.snapshot(vendor_opts)
  assert File.regular?(Path.join(snapshot[:browser_generation], ".complete"))

  check = fn ->
    assert {:ok, "export const example=1;"} = Vendor.read("chunks/example-HASH", [])
    assert :cached = Vendor.prebundle_once(opts)
    assert Vendor.snapshot(vendor_opts) == snapshot

    for plug <- [config, DevServer.init(opts)],
        query <- ["", "?v=#{snapshot[:browser_hash]}&t=#{config.vendor_url_token}"] do
      conn =
        Plug.Test.conn(:get, "/@vendor/chunks/example-HASH.js" <> query) |> DevServer.call(plug)

      assert {conn.status, conn.resp_body} == {200, "export const example=1;"}
    end
  end

  check.()
  Process.put(:check_vendor, fn -> Task.async(check) |> Task.await() end)

  dep = %Mix.Dep{
    app: :example,
    scm: Mix.SCM.Path,
    opts: [dest: child, env: :dev, build: Path.join(build, "lib/example")]
  }

  Mix.Dep.in_dependency(dep, fn _ -> check.() end)
  check.()
  refute File.exists?(Path.join(child, "_build"))

  System.put_env("MIX_BUILD_ROOT", "other")
  assert {:error, :not_found} = Vendor.read("chunks/example-HASH")
  System.put_env("MIX_BUILD_PATH", "custom")
  File.mkdir_p!(Path.dirname(Path.join("custom", chunk)))
  File.write!(Path.join("custom", chunk), "other build")
  File.cd!(child, fn -> assert {:ok, "other build"} = Vendor.read("chunks/example-HASH") end)
end)
