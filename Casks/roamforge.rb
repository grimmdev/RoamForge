cask "roamforge" do
  version "1.5.1"
  sha256 :no_check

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
