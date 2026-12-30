cask "roamforge" do
  version "1.5.2"
  sha256 "28103f3f0937278954522921e02938675a45878923ad37d5a75185e8f3ccefb0"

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
