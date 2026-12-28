cask "nodebar" do
  version "1.4.0"
  sha256 "67161058b12e0f81f934a143dbfd18115efc731536b32fc43085b2680eaf9eee"

  url "https://github.com/luxiaogen/NodeBar/releases/download/v#{version}/NodeBar-v#{version}-arm64.zip"
  name "NodeBar"
  desc "Menu bar monitor for Tailscale connections and remote NVIDIA GPUs"
  homepage "https://github.com/luxiaogen/NodeBar"

  depends_on arch: :arm64
  depends_on macos: :ventura

  app "NodeBar.app"
end
