# Homebrew cask for Hoardless, served straight from this repository:
#   brew tap donaschmi/hoardless https://github.com/Donaschmi/Hoardless
#   brew install --cask hoardless
# It always installs the latest GitHub release (`brew upgrade --cask --greedy hoardless` updates it).
cask "hoardless" do
  version :latest
  sha256 :no_check

  url "https://github.com/Donaschmi/Hoardless/releases/latest/download/Hoardless.zip"
  name "Hoardless"
  desc "Free, open-source storage cleaner"
  homepage "https://donaschmi.github.io/Hoardless/"

  depends_on macos: ">= :ventura"

  app "Hoardless.app"

  # Hoardless is not signed by Apple. Remove the download quarantine so macOS opens it.
  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-dr", "com.apple.quarantine", "#{appdir}/Hoardless.app"],
                   sudo: false
  end

  zap trash: [
    "~/Library/Application Support/Hoardless",
    "~/Library/Caches/io.github.donaschmi.hoardless",
    "~/Library/Preferences/io.github.donaschmi.hoardless.plist",
  ]

  caveats <<~EOS
    Hoardless is not signed by Apple. The cask removes the download quarantine
    so it opens normally. Give it Full Disk Access in System Settings for complete results.
  EOS
end
