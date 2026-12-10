// Arcana Linux :: default Plasma desktop layout
//
// The default wallpaper is the late-morning / evening pair, installed by
// the arcana-desktop-base package as /usr/share/wallpapers/Arcana-late-morning:
//
//   contents/images/       late-morning.png   (light)
//   contents/images_dark/  late-morning.png   (the evening image, dark)
//
// DynamicMode 1 is DynamicMode::DayNight, so Plasma shows the late-morning
// image by day and the evening image at night.
//
// Every other image in the repo's wallpapers/ folder is installed as its own
// wallpaper package, and Debian's desktop-base themes are installed too, so
// all of them are in the chooser next to this pair.
loadTemplate("org.kde.plasma.desktop.defaultPanel")

var desktopsArray = desktopsForActivity(currentActivity());
for (var j = 0; j < desktopsArray.length; j++) {
    desktopsArray[j].wallpaperPlugin = 'org.kde.image';
    desktopsArray[j].currentConfigGroup = ["Wallpaper", "org.kde.image", "General"];
    desktopsArray[j].writeConfig("Image", "file:///usr/share/wallpapers/Arcana-late-morning");
    desktopsArray[j].writeConfig("DynamicMode", 1);
}
