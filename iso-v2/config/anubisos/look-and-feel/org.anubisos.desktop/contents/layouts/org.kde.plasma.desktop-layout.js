// AnubisOS :: default Plasma desktop layout
//
// The default wallpaper is the Adventure Time day/night pair, installed by
// anubisos-port.sh as /usr/share/wallpapers/AnubisOS-adventure-time:
//
//   contents/images/       adventure-time-daytime.jpg   (light)
//   contents/images_dark/  adventure-time-sunrise.jpg   (dark)
//
// DynamicMode 1 is DynamicMode::DayNight, so Plasma shows the daytime image
// by day and the sunrise image at night.
//
// Every other image in the repo's wallpapers/ folder is installed as its own
// wallpaper package, and Debian's desktop-base themes are installed too, so
// all of them are in the chooser next to this pair.
loadTemplate("org.kde.plasma.desktop.defaultPanel")

var desktopsArray = desktopsForActivity(currentActivity());
for (var j = 0; j < desktopsArray.length; j++) {
    desktopsArray[j].wallpaperPlugin = 'org.kde.image';
    desktopsArray[j].currentConfigGroup = ["Wallpaper", "org.kde.image", "General"];
    desktopsArray[j].writeConfig("Image", "file:///usr/share/wallpapers/AnubisOS-adventure-time");
    desktopsArray[j].writeConfig("DynamicMode", 1);
}
