defmodule OXC.NativeDownload do
  @moduledoc false

  # RustlerPrecompiled resolves base_url once, before retrying GET. Move its
  # three retries out one level so a 618 gets a new signed URL (#61). Only
  # retry the backend's fetch error. Integrity and extraction failures are final.
  @fetch_error "Error while downloading precompiled NIF: couldn't fetch NIF from "
  @max_retries 3

  def with_retries(download), do: attempt(download, 0)

  defp attempt(download, count) do
    download.()
  rescue
    error in RuntimeError ->
      if count < @max_retries and String.starts_with?(error.message, @fetch_error) do
        Process.sleep(250 * Integer.pow(2, count))
        attempt(download, count + 1)
      else
        reraise error, __STACKTRACE__
      end
  end
end
