cask "nodebar" do
  version "1.2.0"
  sha256 "81cfaa1a6b573049e6c184a7fe842b551d4aa13a9ddf178631e3d2c12772fbd1"

  url "https://github.com/luxiaogen/NodeBar/releases/download/v#{version}/NodeBar-v#{version}-arm64.zip"
  name "NodeBar"
  desc "Menu bar monitor for Tailscale connections and remote NVIDIA GPUs"
  homepage "https://github.com/luxiaogen/NodeBar"

  depends_on arch: :arm64
  depends_on macos: :ventura

  app "NodeBar.app"
end
