cask "roamforge" do
  version "1.5.4"
  sha256 "d14bd170e5de7ef22e138ff768fb3bed4f50538a7319dfcad83d95092fcd0b97"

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
