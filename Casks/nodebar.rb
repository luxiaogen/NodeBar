cask "nodebar" do
  version "1.9.0"
  sha256 "2039e42f90057ed8c868a61674422de86aaa7131517383dbb41f1b4c6092d58c"

  url "https://github.com/luxiaogen/NodeBar/releases/download/v#{version}/NodeBar-v#{version}-arm64.zip"
  name "NodeBar"
  desc "Menu bar monitor for Tailscale connections and remote NVIDIA GPUs"
  homepage "https://github.com/luxiaogen/NodeBar"

  depends_on arch: :arm64
  depends_on macos: :ventura

  app "NodeBar.app"
end
