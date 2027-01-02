cask "roamforge" do
  version "1.5.5"
  sha256 "80124ff570a5f3c51731884c2ceea32032424b4377ba049aaa9f34f06f9a14e0"

  url "https://github.com/grimmdev/RoamForge/releases/download/v#{version}/roamforge-macos.zip"
  name "RoamForge"
  desc "Cross-platform controller and slicer for FlashForge 3D printers"
  homepage "https://github.com/grimmdev/RoamForge"

  livecheck do
    url :url
    strategy :github_latest
  end

  app "roamforge.app"
end
