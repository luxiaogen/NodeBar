cask "nodebar" do
  version "1.10.0"
  sha256 "e551d8768a5c3226e0e9a9ace558e4c71e4d8b2851c1e8bec9d2b522bb02cf77"

  url "https://github.com/luxiaogen/NodeBar/releases/download/v#{version}/NodeBar-v#{version}-arm64.zip"
  name "NodeBar"
  desc "Menu bar monitor for Tailscale connections and remote NVIDIA GPUs"
  homepage "https://github.com/luxiaogen/NodeBar"

  depends_on arch: :arm64
  depends_on macos: :ventura

  app "NodeBar.app"
end
