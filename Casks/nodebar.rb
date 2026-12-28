cask "nodebar" do
  version "1.5.0"
  sha256 "14c57373b096fa9f262e05cc45ab38f0c6ccd1e5ad1aaa826ed3a02611bc18c3"

  url "https://github.com/luxiaogen/NodeBar/releases/download/v#{version}/NodeBar-v#{version}-arm64.zip"
  name "NodeBar"
  desc "Menu bar monitor for Tailscale connections and remote NVIDIA GPUs"
  homepage "https://github.com/luxiaogen/NodeBar"

  depends_on arch: :arm64
  depends_on macos: :ventura

  app "NodeBar.app"
end
