cask "nodebar" do
  version "1.6.0"
  sha256 "4734d8caf7c50e1aaae879b11cb3f966f0a2369c21d6d14e08c53e45fed784e2"

  url "https://github.com/luxiaogen/NodeBar/releases/download/v#{version}/NodeBar-v#{version}-arm64.zip"
  name "NodeBar"
  desc "Menu bar monitor for Tailscale connections and remote NVIDIA GPUs"
  homepage "https://github.com/luxiaogen/NodeBar"

  depends_on arch: :arm64
  depends_on macos: :ventura

  app "NodeBar.app"
end
