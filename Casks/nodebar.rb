cask "nodebar" do
  version "1.8.0"
  sha256 "b6ca104be5e13aa917b6fb9cc2b7a017af9b39d3f166225a1e1f84be54e24dea"

  url "https://github.com/luxiaogen/NodeBar/releases/download/v#{version}/NodeBar-v#{version}-arm64.zip"
  name "NodeBar"
  desc "Menu bar monitor for Tailscale connections and remote NVIDIA GPUs"
  homepage "https://github.com/luxiaogen/NodeBar"

  depends_on arch: :arm64
  depends_on macos: :ventura

  app "NodeBar.app"
end
