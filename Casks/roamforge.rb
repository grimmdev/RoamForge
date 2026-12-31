cask "roamforge" do
  version "1.5.3"
  sha256 "22efcf1bd73e353934b472e356bccda093d5cbd05b9bc0a44570ace4248a0f5f"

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
