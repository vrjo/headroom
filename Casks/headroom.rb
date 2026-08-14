cask "headroom" do
  version "1.0.0"
  sha256 "f605afb23797e913a83de681c54f9150d5bb5bd7f3903626c9e2019af1cb6e5d"

  url "https://github.com/vrjo/headroom/releases/download/v#{version}/Headroom-#{version}.dmg"
  name "Headroom"
  desc "Menu bar RAM management with memory pressure, process grouping and leak detection"
  homepage "https://github.com/vrjo/headroom"

  depends_on macos: ">= :sonoma"

  app "Headroom.app"

  zap trash: [
    "~/Library/Application Support/Headroom",
    "~/Library/Preferences/com.headroom.app.plist",
  ]
end
