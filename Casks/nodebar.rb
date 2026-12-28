cask "nodebar" do
  version "1.3.0"
  sha256 "b645e97f0c46e428127876f496d6d53a18640275f52a7e957021287d4decc816"

  url "https://github.com/luxiaogen/NodeBar/releases/download/v#{version}/NodeBar-v#{version}-arm64.zip"
  name "NodeBar"
  desc "Menu bar monitor for Tailscale connections and remote NVIDIA GPUs"
  homepage "https://github.com/luxiaogen/NodeBar"

  depends_on arch: :arm64
  depends_on macos: :ventura

  app "NodeBar.app"
end
