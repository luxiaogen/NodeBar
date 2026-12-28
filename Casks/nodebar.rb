cask "nodebar" do
  version "1.7.0"
  sha256 "63e99cc5419b7536c7f2f9446db8c49063c9c3d2a7eca38d02179140a9a9c2d1"

  url "https://github.com/luxiaogen/NodeBar/releases/download/v#{version}/NodeBar-v#{version}-arm64.zip"
  name "NodeBar"
  desc "Menu bar monitor for Tailscale connections and remote NVIDIA GPUs"
  homepage "https://github.com/luxiaogen/NodeBar"

  depends_on arch: :arm64
  depends_on macos: :ventura

  app "NodeBar.app"
end
