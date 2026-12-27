cask "nodebar" do
  version "1.1.0"
  sha256 "f43b9600e014af4bc1ceac8386400e0fbf4ae2928ffe499f3c28fe4835e469c1"

  url "https://github.com/luxiaogen/NodeBar/releases/download/v#{version}/NodeBar-v#{version}-arm64.zip"
  name "NodeBar"
  desc "Menu bar monitor for Tailscale connections and remote NVIDIA GPUs"
  homepage "https://github.com/luxiaogen/NodeBar"

  depends_on arch: :arm64
  depends_on macos: :ventura

  app "NodeBar.app"
end
