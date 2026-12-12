import '../services/language_service.dart';

class AppStrings {
  static SupportedLanguage get _currentLanguage =>
      LanguageService.instance.currentLanguage;

  // App Information
  static String get appName => "EL-Saver";
  static String get appSlogan {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Pemutar Video Ultimate Anda";
      case SupportedLanguage.english:
        return "Your Ultimate Video Saver";
    }
  }

  // UI Elements
  static String get videoLink {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tautan video";
      case SupportedLanguage.english:
        return "Video link";
    }
  }

  static String get inputLinkFieldText {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tempel tautan video di sini";
      case SupportedLanguage.english:
        return "Paste video link here";
    }
  }

  static String get download {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Unduh";
      case SupportedLanguage.english:
        return "Download";
    }
  }

  static String get paste {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tempel";
      case SupportedLanguage.english:
        return "Paste";
    }
  }

  static String get downloading {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Mengunduh...";
      case SupportedLanguage.english:
        return "Downloading...";
    }
  }

  static String get downloads {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Unduhan";
      case SupportedLanguage.english:
        return "Downloads";
    }
  }

  static String get videoLinkRequired {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tautan video diperlukan";
      case SupportedLanguage.english:
        return "Video link is Required";
    }
  }

  static String get downloadSuccess {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Unduhan berhasil";
      case SupportedLanguage.english:
        return "Download success";
    }
  }

  static String get play {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Putar";
      case SupportedLanguage.english:
        return "Play";
    }
  }

  static String get retryDownload {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Coba unduh lagi";
      case SupportedLanguage.english:
        return "Retry download";
    }
  }

  static String get downloadFall {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Unduhan gagal";
      case SupportedLanguage.english:
        return "Download failed";
    }
  }

  static String get permissionsRequired {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Izin diperlukan, Silakan terima izin dan coba lagi";
      case SupportedLanguage.english:
        return "Permissions is required, Please accept permissions and try again";
    }
  }

  static String get oldDownloads {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Unduhan Lama";
      case SupportedLanguage.english:
        return "Old Downloads";
    }
  }

  static String get darkMode {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Mode Gelap";
      case SupportedLanguage.english:
        return "Dark Mode";
    }
  }

  static String get lightMode {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Mode Terang";
      case SupportedLanguage.english:
        return "Light Mode";
    }
  }

  // Language Settings
  static String get language {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Bahasa";
      case SupportedLanguage.english:
        return "Language";
    }
  }

  static String get languageSettings {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Pengaturan Bahasa";
      case SupportedLanguage.english:
        return "Language Settings";
    }
  }

  static String get chooseLanguage {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Pilih Bahasa";
      case SupportedLanguage.english:
        return "Choose Language";
    }
  }

  static String get supportedPlatforms {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Platform yang Didukung:";
      case SupportedLanguage.english:
        return "Supported Platforms:";
    }
  }

  // Recent Downloads
  static String get recentDownloads {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Unduhan Terbaru";
      case SupportedLanguage.english:
        return "Recent Downloads";
    }
  }

  static String get viewAll {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Lihat Semua";
      case SupportedLanguage.english:
        return "View All";
    }
  }

  static String get noDownloadsYet {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Belum ada unduhan";
      case SupportedLanguage.english:
        return "No downloads yet";
    }
  }

  // Update Dialog
  static String get updateAvailable {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Update Tersedia!";
      case SupportedLanguage.english:
        return "Update Available!";
    }
  }

  static String get downloadAndInstall {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Download & Install";
      case SupportedLanguage.english:
        return "Download & Install";
    }
  }

  static String get later {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Nanti saja";
      case SupportedLanguage.english:
        return "Later";
    }
  }

  static String get checkUpdate {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Periksa Update";
      case SupportedLanguage.english:
        return "Check for Update";
    }
  }

  static String get appUpToDate {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Aplikasi sudah versi terbaru!";
      case SupportedLanguage.english:
        return "App is up to date!";
    }
  }

  static String get appInfo {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Info Aplikasi";
      case SupportedLanguage.english:
        return "App Info";
    }
  }

  // Helper method to get localized platform name
  static String getPlatformName(String platform) {
    if (_currentLanguage == SupportedLanguage.indonesian) {
      switch (platform.toLowerCase()) {
        case 'facebook':
          return 'Facebook';
        case 'instagram':
          return 'Instagram';
        case 'threads':
          return 'Threads';
        case 'tiktok':
          return 'TikTok';
        case 'youtube':
          return 'YouTube';
        case 'youtubemusic':
          return 'YouTube Music';
        case 'twitter':
          return 'Twitter/X';
        case 'bilibili':
          return 'Bilibili';
        default:
          return platform;
      }
    }
    return platform; // English names are already correct
  }

  // --- Downloads screen: filter & sort --------------------------------------

  static String get filterSort {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Filter & Urutkan";
      case SupportedLanguage.english:
        return "Filter & Sort";
    }
  }

  static String get filterSortDownloads {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Filter & Urutkan Unduhan";
      case SupportedLanguage.english:
        return "Filter & Sort Downloads";
    }
  }

  static String get sortBy {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Urutkan:";
      case SupportedLanguage.english:
        return "Sort by:";
    }
  }

  static String get filterByPlatform {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Filter berdasarkan Platform:";
      case SupportedLanguage.english:
        return "Filter by Platform:";
    }
  }

  static String get allPlatforms {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Semua Platform";
      case SupportedLanguage.english:
        return "All Platforms";
    }
  }

  static String get newestFirst {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Terbaru";
      case SupportedLanguage.english:
        return "Newest First";
    }
  }

  static String get oldestFirst {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Terlama";
      case SupportedLanguage.english:
        return "Oldest First";
    }
  }

  static String get byPlatform {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Berdasarkan Platform";
      case SupportedLanguage.english:
        return "By Platform";
    }
  }

  // --- Downloads screen: items -----------------------------------------------

  static String get downloadPaused {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Unduhan Dijeda";
      case SupportedLanguage.english:
        return "Download Paused";
    }
  }

  static String get openDownloadedFile {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Buka file yang diunduh";
      case SupportedLanguage.english:
        return "Open downloaded file";
    }
  }

  static String get deleteDownload {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Hapus Unduhan";
      case SupportedLanguage.english:
        return "Delete Download";
    }
  }

  static String get deleteDownloadMessage {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Hapus unduhan ini dari riwayat dan hapus filenya?";
      case SupportedLanguage.english:
        return "Do you want to delete this download from history and remove the file?";
    }
  }

  static String get cancel {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Batal";
      case SupportedLanguage.english:
        return "Cancel";
    }
  }

  static String get removeFromHistory {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Hapus dari Riwayat";
      case SupportedLanguage.english:
        return "Remove from History";
    }
  }

  static String get deleteFile {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Hapus File";
      case SupportedLanguage.english:
        return "Delete File";
    }
  }

  static String get delete {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Hapus";
      case SupportedLanguage.english:
        return "Delete";
    }
  }

  static String get deleteFilePermanentlyMessage {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Hapus file unduhan ini secara permanen? Tindakan ini tidak dapat dibatalkan.";
      case SupportedLanguage.english:
        return "Delete this downloaded file permanently? This cannot be undone.";
    }
  }

  static String get justNow {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Baru saja";
      case SupportedLanguage.english:
        return "Just now";
    }
  }

  static String minutesAgo(int minutes) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "${minutes}m lalu";
      case SupportedLanguage.english:
        return "${minutes}m ago";
    }
  }

  static String hoursAgo(int hours) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "${hours}j lalu";
      case SupportedLanguage.english:
        return "${hours}h ago";
    }
  }

  static String daysAgo(int days) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "${days}h lalu";
      case SupportedLanguage.english:
        return "${days}d ago";
    }
  }

  static String get calculating {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Menghitung...";
      case SupportedLanguage.english:
        return "Calculating...";
    }
  }

  static String get downloaded {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Diunduh";
      case SupportedLanguage.english:
        return "Downloaded";
    }
  }

  static String get downloadedVideo {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Video Terunduh";
      case SupportedLanguage.english:
        return "Downloaded Video";
    }
  }

  static String get unknownSize {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Ukuran tidak diketahui";
      case SupportedLanguage.english:
        return "Unknown size";
    }
  }

  static String get unknownTime {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Waktu tidak diketahui";
      case SupportedLanguage.english:
        return "Unknown time";
    }
  }

  static String get fileNotFound {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "File tidak ditemukan";
      case SupportedLanguage.english:
        return "File not found";
    }
  }

  static String get noAppCanOpenFile {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tidak ada aplikasi yang dapat membuka file ini.";
      case SupportedLanguage.english:
        return "No app can open this file.";
    }
  }

  static String get closeImageViewer {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tutup penampil gambar";
      case SupportedLanguage.english:
        return "Close image viewer";
    }
  }

  static String get imagePreview {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Pratinjau Gambar";
      case SupportedLanguage.english:
        return "Image preview";
    }
  }

  static String get downloadedImagePreview {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Pratinjau gambar yang diunduh";
      case SupportedLanguage.english:
        return "Downloaded image preview";
    }
  }

  static String get unableToDisplayImage {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tidak dapat menampilkan gambar ini.";
      case SupportedLanguage.english:
        return "Unable to display this image.";
    }
  }

  static String get savingToGallery {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Menyimpan ke galeri...";
      case SupportedLanguage.english:
        return "Saving to gallery...";
    }
  }

  static String get savedToGallery {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tersimpan ke galeri!";
      case SupportedLanguage.english:
        return "Saved to gallery!";
    }
  }

  static String videoPlayFailed(String error) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Gagal memutar video: $error";
      case SupportedLanguage.english:
        return "Failed to play video: $error";
    }
  }

  // --- Downloader screen -----------------------------------------------------

  static String restrictedContentTitle(String platformName) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Konten $platformName Dibatasi";
      case SupportedLanguage.english:
        return "$platformName Content Restricted";
    }
  }

  static String restrictedContentExplanation(String platformName) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "$platformName menolak pengambilan video ini karena konten "
            "bersifat privat, khusus anggota, atau dibatasi oleh platform.";
      case SupportedLanguage.english:
        return "$platformName refused to fetch this video because the content "
            "is private, members-only, or restricted by the platform.";
    }
  }

  static String get restrictedContentHint {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Pastikan unggahan bersifat publik dan bukan konten privat, "
            "lalu coba lagi beberapa saat.";
      case SupportedLanguage.english:
        return "Make sure the post is public and not private, then try again "
            "shortly.";
    }
  }

  static String get notNow {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Nanti";
      case SupportedLanguage.english:
        return "Not now";
    }
  }

  static String get failedToFetchVideo {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Gagal mengambil video";
      case SupportedLanguage.english:
        return "Failed to fetch video";
    }
  }

  static String get premiumActive {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Premium aktif";
      case SupportedLanguage.english:
        return "Premium active";
    }
  }

  static String get buyPremiumNoAds {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Beli Premium - tanpa iklan";
      case SupportedLanguage.english:
        return "Buy Premium - ad-free";
    }
  }

  static String qualityOptionsAvailable(int count) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "$count opsi kualitas tersedia";
      case SupportedLanguage.english:
        return "$count quality option${count == 1 ? '' : 's'} available";
    }
  }

  static String get selectQuality {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Pilih Kualitas";
      case SupportedLanguage.english:
        return "Select Quality";
    }
  }

  static String durationMinSec(int minutes, int seconds) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "$minutes mnt $seconds dtk";
      case SupportedLanguage.english:
        return "$minutes min $seconds sec";
    }
  }

  static String durationSec(int seconds) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "$seconds dtk";
      case SupportedLanguage.english:
        return "$seconds sec";
    }
  }

  static String get audioMp3 {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Audio (MP3)";
      case SupportedLanguage.english:
        return "Audio (MP3)";
    }
  }

  static String get sourceNoLongerAvailable {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Sumber unduhan tidak tersedia lagi";
      case SupportedLanguage.english:
        return "Download source is no longer available";
    }
  }

  static String get cobaltYoutubeAuthRequired {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Video ini membutuhkan autentikasi YouTube di server. Hubungi admin server Cobalt untuk konfigurasi cookies YouTube.";
      case SupportedLanguage.english:
        return "This video requires YouTube authentication on the server. Contact the Cobalt server admin to configure YouTube cookies.";
    }
  }

  static String get invalidOrUnsupportedLink {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Link tidak valid atau tidak didukung.";
      case SupportedLanguage.english:
        return "Invalid or unsupported link.";
    }
  }

  static String get cannotAccessContent {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tidak bisa mengakses konten. Video mungkin private, dihapus, atau platform membutuhkan cookies di server.";
      case SupportedLanguage.english:
        return "Cannot access this content. The video may be private, deleted, or the platform requires cookies on the server.";
    }
  }

  static String get tunnelNotValidForVideo {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tunnel tidak valid untuk video ini.";
      case SupportedLanguage.english:
        return "The stream link is not valid for this video.";
    }
  }

  static String get serverCannotProcessVideo {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Server tidak bisa memproses video ini. Coba video lain atau hubungi admin server.";
      case SupportedLanguage.english:
        return "The server cannot process this video. Try another video or contact the server admin.";
    }
  }

  static String get failedToExtractAudio {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Gagal mengekstrak audio";
      case SupportedLanguage.english:
        return "Failed to extract audio";
    }
  }

  static String get failedToPrepareMedia {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Gagal menyiapkan media";
      case SupportedLanguage.english:
        return "Failed to prepare media";
    }
  }

  static String get mediaUrlEmpty {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Media URL kosong";
      case SupportedLanguage.english:
        return "Media URL is empty";
    }
  }

  static String get videoLinkEmpty {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tautan video tidak boleh kosong";
      case SupportedLanguage.english:
        return "Video link cannot be empty";
    }
  }

  static String get savePathEmpty {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Path penyimpanan tidak boleh kosong";
      case SupportedLanguage.english:
        return "Save path cannot be empty";
    }
  }

  static String get downloadFailedFileNotCreated {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Unduhan gagal: File tidak berhasil dibuat";
      case SupportedLanguage.english:
        return "Download failed: File was not created";
    }
  }

  static String get downloadFailedFileEmpty {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Unduhan gagal: File kosong";
      case SupportedLanguage.english:
        return "Download failed: File is empty";
    }
  }

  static String authRequiredMessage(String platformName) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Video $platformName tidak dapat diambil karena konten bersifat privat atau dibatasi oleh platform. Pastikan tautan bersifat publik atau coba lagi beberapa saat.";
      case SupportedLanguage.english:
        return "This $platformName video cannot be fetched because it is private or restricted by the platform. Make sure the link is public or try again shortly.";
    }
  }

  static String rateLimitedMessage(String platformName) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Permintaan ke $platformName sedang dibatasi (429). Tunggu beberapa menit sebelum mencoba lagi.";
      case SupportedLanguage.english:
        return "Requests to $platformName are currently rate-limited (429). Please wait a few minutes before trying again.";
    }
  }

  static String get trialUnavailableOrExpired {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Trial gratis 3 hari sudah pernah digunakan atau belum tersedia di perangkat ini.";
      case SupportedLanguage.english:
        return "The 3-day free trial has already been used or is unavailable on this device.";
    }
  }

  // --- Legal & About ---------------------------------------------------------

  static String get privacyPolicy {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Kebijakan Privasi";
      case SupportedLanguage.english:
        return "Privacy Policy";
    }
  }

  static String get termsOfService {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Ketentuan Layanan";
      case SupportedLanguage.english:
        return "Terms of Service";
    }
  }

  static String get version {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Versi";
      case SupportedLanguage.english:
        return "Version";
    }
  }

  static String get packageLabel {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Package";
      case SupportedLanguage.english:
        return "Package";
    }
  }

  static String get login {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Login";
      case SupportedLanguage.english:
        return "Login";
    }
  }

  static String get waitingForLogin {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Menunggu login...";
      case SupportedLanguage.english:
        return "Waiting for login...";
    }
  }

  static String platformNotSupported(String platform) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Login $platform belum didukung di aplikasi.";
      case SupportedLanguage.english:
        return "Login for $platform is not supported in the app yet.";
    }
  }

  static String get manualLoginInstruction {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Login di halaman ini, lalu tekan tombol 'Selesai Login'.";
      case SupportedLanguage.english:
        return "Log in on this page, then press the 'Finish Login' button.";
    }
  }

  static String get loginDetectedExtracting {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Login terdeteksi, mengambil cookies...";
      case SupportedLanguage.english:
        return "Login detected, extracting cookies...";
    }
  }

  static String get cookiesNotAvailable {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Cookies belum tersedia.";
      case SupportedLanguage.english:
        return "Cookies not available yet.";
    }
  }

  static String get loginNotDetected {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Login belum terdeteksi. Pastikan sudah sign-in, lalu tekan 'Selesai Login'.";
      case SupportedLanguage.english:
        return "Login not detected. Make sure you're signed in, then press 'Finish Login'.";
    }
  }

  static String get extractCookiesFailed {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Gagal mengambil cookies.";
      case SupportedLanguage.english:
        return "Failed to extract cookies.";
    }
  }

  static String loginTitle(String name) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Login $name";
      case SupportedLanguage.english:
        return "Log in to $name";
    }
  }

  static String get extractingCookies {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Mengambil cookies...";
      case SupportedLanguage.english:
        return "Extracting cookies...";
    }
  }

  static String get finishLogin {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Selesai Login";
      case SupportedLanguage.english:
        return "Finish Login";
    }
  }

  // --- WhatsApp status -------------------------------------------------------

  static String get whatsappStatus {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Status WhatsApp";
      case SupportedLanguage.english:
        return "WhatsApp Status";
    }
  }

  static String get statusSavedToGallery {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Status tersimpan ke galeri ✔";
      case SupportedLanguage.english:
        return "Status saved to gallery ✔";
    }
  }

  static String get filePermissionNeeded {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Butuh izin akses file";
      case SupportedLanguage.english:
        return "File access permission needed";
    }
  }

  static String get whatsappPermissionMessage {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Status WhatsApp tersimpan di folder tersembunyi WhatsApp. Aktifkan izin \"All files access\" untuk EL-Saver agar aplikasi bisa membacanya.";
      case SupportedLanguage.english:
        return "WhatsApp statuses are stored in a hidden WhatsApp folder. Enable the \"All files access\" permission for EL-Saver so the app can read them.";
    }
  }

  static String get grantPermission {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Berikan Izin";
      case SupportedLanguage.english:
        return "Grant Permission";
    }
  }

  static String get loadFailed {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Gagal memuat";
      case SupportedLanguage.english:
        return "Failed to load";
    }
  }

  static String get tryAgain {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Coba Lagi";
      case SupportedLanguage.english:
        return "Try Again";
    }
  }

  static String get noStatusYet {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Belum ada status";
      case SupportedLanguage.english:
        return "No statuses yet";
    }
  }

  static String get emptyStatusGuide {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "1. Buka WhatsApp, lihat status temanmu\n2. Kembali ke sini dan tarik ke bawah untuk refresh\n\nStatus hanya tersedia selama 24 jam di WhatsApp.";
      case SupportedLanguage.english:
        return "1. Open WhatsApp and view your friends' statuses\n2. Come back here and pull down to refresh\n\nStatuses are only available for 24 hours on WhatsApp.";
    }
  }

  static String get cannotPlayMedia {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tidak bisa memutar media ini. File mungkin sudah terhapus dari WhatsApp.";
      case SupportedLanguage.english:
        return "Can't play this media. The file may have been deleted from WhatsApp.";
    }
  }

  // --- Premium purchase ------------------------------------------------------

  static String get loadPackagesFailed {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tidak bisa memuat paket. Periksa koneksi internet lalu coba lagi.";
      case SupportedLanguage.english:
        return "Can't load packages. Check your internet connection and try again.";
    }
  }

  static String get createOrderFailed {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Gagal membuat order. Coba lagi.";
      case SupportedLanguage.english:
        return "Failed to create order. Try again.";
    }
  }

  static String get paymentConfirmed {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Pembayaran terkonfirmasi! Premium aktif 🎉";
      case SupportedLanguage.english:
        return "Payment confirmed! Premium is active 🎉";
    }
  }

  static String get paymentNotConfirmedYet {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Belum terkonfirmasi. Kami terus memeriksa otomatis.";
      case SupportedLanguage.english:
        return "Not confirmed yet. We'll keep checking automatically.";
    }
  }

  static String get checkStatusFailed {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Gagal memeriksa status. Coba lagi.";
      case SupportedLanguage.english:
        return "Failed to check status. Try again.";
    }
  }

  static String get buyPremium {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Beli Premium";
      case SupportedLanguage.english:
        return "Buy Premium";
    }
  }

  static String get premiumInfoCard {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Premium = tanpa iklan, sekali bayar untuk perangkat ini. Pilih paket, bayar, dan lisensi terpasang otomatis — tanpa memasukkan kode manual.";
      case SupportedLanguage.english:
        return "Premium = no ads, one-time payment for this device. Pick a package, pay, and the license is installed automatically — no manual code entry.";
    }
  }

  static String get activeForeverOnDevice {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Aktif selamanya di perangkat ini";
      case SupportedLanguage.english:
        return "Active forever on this device";
    }
  }

  static String activeDaysOnDevice(int days) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Aktif $days hari di perangkat ini";
      case SupportedLanguage.english:
        return "Active for $days days on this device";
    }
  }

  static String get scanToPay {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Scan dengan GoPay / DANA / OVO / m-banking";
      case SupportedLanguage.english:
        return "Scan with GoPay / DANA / OVO / m-banking";
    }
  }

  static String totalLabel(String amount) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Total: $amount";
      case SupportedLanguage.english:
        return "Total: $amount";
    }
  }

  static String orderNumber(String orderId) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Nomor pesanan: $orderId";
      case SupportedLanguage.english:
        return "Order number: $orderId";
    }
  }

  static String orderTitle(String packageName) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Pesanan $packageName";
      case SupportedLanguage.english:
        return "Order: $packageName";
    }
  }

  static String get waitingForPayment {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Menunggu pembayaran. Lisensi akan aktif otomatis begitu pembayaran terdeteksi.";
      case SupportedLanguage.english:
        return "Waiting for payment. The license will activate automatically once payment is detected.";
    }
  }

  static String get purchaseHistory {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Riwayat Pembelian";
      case SupportedLanguage.english:
        return "Purchase History";
    }
  }

  static String get emptyPurchaseHistory {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Belum ada riwayat pembelian.";
      case SupportedLanguage.english:
        return "No purchases yet.";
    }
  }

  static String get statusPending {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Menunggu Bayar";
      case SupportedLanguage.english:
        return "Pending";
    }
  }

  static String get statusPaid {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Lunas";
      case SupportedLanguage.english:
        return "Paid";
    }
  }

  static String get unpaidOrderBanner {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Kamu punya pesanan yang belum dibayar.";
      case SupportedLanguage.english:
        return "You have an unpaid order.";
    }
  }

  static String get statusCancelled {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Dibatalkan";
      case SupportedLanguage.english:
        return "Cancelled";
    }
  }

  static String get cancelOrderConfirm {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Batalkan pesanan ini? Nomor pesanan tidak bisa digunakan lagi.";
      case SupportedLanguage.english:
        return "Cancel this order? The order number can no longer be used.";
    }
  }

  static String get yes {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Ya";
      case SupportedLanguage.english:
        return "Yes";
    }
  }

  static String get resumePayment {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Lanjutkan Pembayaran";
      case SupportedLanguage.english:
        return "Resume Payment";
    }
  }

  static String get copyExactAmount {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Salin Nominal";
      case SupportedLanguage.english:
        return "Copy Amount";
    }
  }

  static String get amountCopied {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Nominal disalin";
      case SupportedLanguage.english:
        return "Amount copied";
    }
  }

  static String get exactAmountNote {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Bayar dengan nominal PERSIS (termasuk angka unik di belakang) agar terdeteksi otomatis.";
      case SupportedLanguage.english:
        return "Pay the EXACT amount (including the unique cents) so it is detected automatically.";
    }
  }

  static String get iAlreadyPaidCheckNow {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Saya Sudah Bayar — Cek Sekarang";
      case SupportedLanguage.english:
        return "I've Already Paid — Check Now";
    }
  }

  static String get cancelOrder {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Batalkan";
      case SupportedLanguage.english:
        return "Cancel";
    }
  }

  // --- Permissions nudge & update dialog --------------------------------------

  static String get completeAppPermissions {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Lengkapi izin aplikasi";
      case SupportedLanguage.english:
        return "Complete App Permissions";
    }
  }

  static String get permissionNudgeContent {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Versi baru EL-Saver butuh izin tambahan: akses media (fitur Status WhatsApp) dan akses file lengkap. Tanpa itu, sebagian fitur tidak berfungsi.\n\nAktifkan sekarang? Prosesnya cepat, tinggal ikuti beberapa halaman pengaturan.";
      case SupportedLanguage.english:
        return "The new version of EL-Saver needs additional permissions: media access (WhatsApp Status feature) and full file access. Without them, some features won't work.\n\nActivate now? It's quick — just follow a few settings pages.";
    }
  }

  static String get activateNow {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Aktifkan Sekarang";
      case SupportedLanguage.english:
        return "Activate Now";
    }
  }

  static String get downloadingUpdate {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Mengunduh Update...";
      case SupportedLanguage.english:
        return "Downloading Update...";
    }
  }

  static String get waitingForInstaller {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Menunggu installer...";
      case SupportedLanguage.english:
        return "Waiting for installer...";
    }
  }

  static String get failed {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Gagal";
      case SupportedLanguage.english:
        return "Failed";
    }
  }

  static String get installerPopupInstruction {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Ikuti popup installer yang muncul di layar untuk menyelesaikan pembaruan. Aplikasi jangan ditutup sampai install selesai.";
      case SupportedLanguage.english:
        return "Follow the installer popup on screen to complete the update. Don't close the app until the installation is finished.";
    }
  }

  static String versionUpgrade(String from, String to) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "v$from → v$to";
      case SupportedLanguage.english:
        return "v$from → v$to";
    }
  }

  static String get doNotCloseThisDialog {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Jangan tutup dialog ini";
      case SupportedLanguage.english:
        return "Don't close this dialog";
    }
  }

  static String get reopenInstaller {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Buka Installer Lagi";
      case SupportedLanguage.english:
        return "Reopen Installer";
    }
  }

  static String get close {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tutup";
      case SupportedLanguage.english:
        return "Close";
    }
  }

  static String get installManually {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Install Manual";
      case SupportedLanguage.english:
        return "Install Manually";
    }
  }

  static String get cannotOpenSystemInstaller {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tidak bisa membuka installer sistem. Coba lagi.";
      case SupportedLanguage.english:
        return "Can't open the system installer. Try again.";
    }
  }

  static String get downloadFailedRetry {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Download gagal. Coba lagi.";
      case SupportedLanguage.english:
        return "Download failed. Try again.";
    }
  }

  static String get cannotOpenInstaller {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tidak bisa membuka installer";
      case SupportedLanguage.english:
        return "Can't open the installer";
    }
  }

  // Local notifications
  static String get notifDownloading {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Mengunduh";
      case SupportedLanguage.english:
        return "Downloading";
    }
  }

  static String get notifDownloadComplete {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Unduhan selesai";
      case SupportedLanguage.english:
        return "Download complete";
    }
  }

  static String get notifDownloadFailed {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Unduhan gagal";
      case SupportedLanguage.english:
        return "Download failed";
    }
  }

  static String get notifUpdateAvailable {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Versi baru tersedia";
      case SupportedLanguage.english:
        return "New version available";
    }
  }

  static String notifUpdateBody(String version) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "EL-Saver v$version siap diperbarui. Ketuk untuk membuka.";
      case SupportedLanguage.english:
        return "EL-Saver v$version is ready to install. Tap to open.";
    }
  }

  static String get tabHome {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Beranda";
      case SupportedLanguage.english:
        return "Home";
    }
  }

  static String get tabStatus {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Status";
      case SupportedLanguage.english:
        return "Status";
    }
  }

  static String get tabSettings {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Pengaturan";
      case SupportedLanguage.english:
        return "Settings";
    }
  }

  static String get pitchTitle {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Kepoin iklan tadi?";
      case SupportedLanguage.english:
        return "Tired of those ads?";
    }
  }

  static String get pitchBody {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Premium mulai Rp55/hari (sekitar Rp1.667/bulan), semua iklan hilang dan download tanpa gangguan. Tersedia trial gratis 3 hari.";
      case SupportedLanguage.english:
        return "Premium from Rp55/day (about Rp1,667/month), no ads and uninterrupted downloads. 3-day free trial available.";
    }
  }

  static String get pitchCta {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Coba Gratis / Lihat Premium";
      case SupportedLanguage.english:
        return "Try Free / See Premium";
    }
  }

  static String get promoTitle {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Coba Premium Gratis 3 Hari";
      case SupportedLanguage.english:
        return "Try Premium Free for 3 Days";
    }
  }

  static String get promoBody {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tanpa iklan, download tanpa gangguan, langsung aktif sekali tap. Tanpa pembayaran — habis 3 hari kembali normal.";
      case SupportedLanguage.english:
        return "Ad-free, uninterrupted downloads, active with one tap. No payment needed — back to normal after 3 days.";
    }
  }

  static String get promoCta {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Aktifkan Trial Gratis";
      case SupportedLanguage.english:
        return "Activate Free Trial";
    }
  }

  static String get serverConnectionError {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Gagal terhubung ke server EL-Saver. Periksa internet, Private DNS/VPN, atau coba ganti Wi-Fi/data seluler.";
      case SupportedLanguage.english:
        return "Could not connect to the EL-Saver server. Check your internet, Private DNS/VPN, or switch Wi-Fi/mobile data.";
    }
  }

  static String get serverTlsError {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Koneksi aman (TLS/SSL) ke server ditolak jaringan. Coba matikan VPN/Private DNS sementara atau ganti jaringan.";
      case SupportedLanguage.english:
        return "Secure (TLS/SSL) connection to the server was blocked by your network. Try disabling VPN/Private DNS or switching networks.";
    }
  }

  static String get serverTimeoutError {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Server terlalu lama merespons (timeout). Coba lagi beberapa saat lagi.";
      case SupportedLanguage.english:
        return "The server took too long to respond (timeout). Please try again shortly.";
    }
  }

  static String serverHttpError(int statusCode) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Server mengembalikan error HTTP $statusCode. Coba lagi atau gunakan tautan lain.";
      case SupportedLanguage.english:
        return "Server returned HTTP $statusCode. Try again or use a different link.";
    }
  }

  static String get invalidLinkError {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tautan tidak valid. Pastikan menempel tautan http/https yang benar.";
      case SupportedLanguage.english:
        return "Invalid link. Make sure you paste a valid http/https URL.";
    }
  }

  static String get serverBotChallengeError {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "YouTube sedang meminta verifikasi keamanan di server. Coba lagi sebentar atau perbarui cookie YouTube di panel admin.";
      case SupportedLanguage.english:
        return "YouTube requested a bot verification check on the server. Please try again shortly or refresh YouTube cookies in the admin panel.";
    }
  }

  static String get preparingMedia {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Menyiapkan media di server...";
      case SupportedLanguage.english:
        return "Preparing media on server...";
    }
  }

  static String get fetchingMediaInfo {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Mengambil info media...";
      case SupportedLanguage.english:
        return "Fetching media info...";
    }
  }

  // --- Settings hub ----------------------------------------------------------

  static String get settingsSubtitle {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Preferensi unduhan, tampilan, penyimpanan & info aplikasi";
      case SupportedLanguage.english:
        return "Download preferences, display, storage & app info";
    }
  }

  static String get settingsRefreshTooltip {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Muat ulang status";
      case SupportedLanguage.english:
        return "Refresh status";
    }
  }

  static String get settingsAdsDisabledSubtitle {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Iklan dinonaktifkan di perangkat ini";
      case SupportedLanguage.english:
        return "Ads are disabled on this device";
    }
  }

  static String get settingsUpgradeSubtitle {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Unduh tanpa gangguan iklan, tersedia uji coba gratis 3 hari";
      case SupportedLanguage.english:
        return "Download without ads, 3-day free trial available";
    }
  }

  static String get settingsPremiumTitle {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "EL-Saver Premium";
      case SupportedLanguage.english:
        return "EL-Saver Premium";
    }
  }

  static String settingsExpiresOn(String formattedDate) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Aktif hingga $formattedDate";
      case SupportedLanguage.english:
        return "Active until $formattedDate";
    }
  }

  static String get settingsManageCta {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Kelola";
      case SupportedLanguage.english:
        return "Manage";
    }
  }

  static String get settingsUpgradeCta {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Upgrade";
      case SupportedLanguage.english:
        return "Upgrade";
    }
  }

  static String get settingsOrderHistory {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Riwayat Transaksi";
      case SupportedLanguage.english:
        return "Order History";
    }
  }

  static String get settingsSectionAppearance {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tampilan";
      case SupportedLanguage.english:
        return "Appearance";
    }
  }

  static String get settingsThemeTitle {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tema Aplikasi";
      case SupportedLanguage.english:
        return "App Theme";
    }
  }

  static String get settingsThemeDark {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Gelap";
      case SupportedLanguage.english:
        return "Dark";
    }
  }

  static String get settingsThemeLight {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Terang";
      case SupportedLanguage.english:
        return "Light";
    }
  }

  static String get settingsLanguageTitle {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Bahasa";
      case SupportedLanguage.english:
        return "Language";
    }
  }

  static String get settingsLanguageId {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Indonesia";
      case SupportedLanguage.english:
        return "Indonesian";
    }
  }

  static String get settingsLanguageEn {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Inggris";
      case SupportedLanguage.english:
        return "English";
    }
  }

  static String get settingsSectionDownloader {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Unduhan & Media";
      case SupportedLanguage.english:
        return "Downloads & Media";
    }
  }

  static String get settingsDefaultQualityTitle {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Kualitas Video Default";
      case SupportedLanguage.english:
        return "Default Video Quality";
    }
  }

  static String get settingsDefaultQualityDesc {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Resolusi yang diprioritaskan saat mengambil video";
      case SupportedLanguage.english:
        return "Preferred resolution pre-selected when fetching videos";
    }
  }

  static String get settingsQualityHighest {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tertinggi";
      case SupportedLanguage.english:
        return "Highest";
    }
  }

  static String get settingsQuality1080 {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "1080p Full HD";
      case SupportedLanguage.english:
        return "1080p Full HD";
    }
  }

  static String get settingsQuality720 {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "720p HD";
      case SupportedLanguage.english:
        return "720p HD";
    }
  }

  static String get settingsQuality480 {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "480p SD";
      case SupportedLanguage.english:
        return "480p SD";
    }
  }

  static String get settingsQuality360 {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "360p Hemat";
      case SupportedLanguage.english:
        return "360p Data Saver";
    }
  }

  static String get settingsAutoSaveGalleryTitle {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Simpan Otomatis ke Galeri";
      case SupportedLanguage.english:
        return "Auto-Save to Gallery";
    }
  }

  static String get settingsAutoSaveGalleryDesc {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Salin video & foto ke album galeri EL-Saver setelah selesai";
      case SupportedLanguage.english:
        return "Copy videos & photos into the EL-Saver gallery album on completion";
    }
  }

  static String get settingsAutoFetchSharedTitle {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Ambil Otomatis Tautan Masuk";
      case SupportedLanguage.english:
        return "Auto-Fetch Shared Links";
    }
  }

  static String get settingsAutoFetchSharedDesc {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Langsung buka pilihan kualitas saat menerima tautan dari aplikasi lain";
      case SupportedLanguage.english:
        return "Open quality picker right away when a link is shared from another app";
    }
  }

  static String get settingsSectionNotifications {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Notifikasi & Izin";
      case SupportedLanguage.english:
        return "Notifications & Permissions";
    }
  }

  static String get settingsDownloadNotifTitle {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Notifikasi Unduhan & Update";
      case SupportedLanguage.english:
        return "Download & Update Alerts";
    }
  }

  static String get settingsDownloadNotifDesc {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tampilkan progres unduhan, hasil selesai, dan info pembaruan";
      case SupportedLanguage.english:
        return "Show download progress, completion status, and app updates";
    }
  }

  static String get settingsPermissionMedia {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Akses Media & Penyimpanan";
      case SupportedLanguage.english:
        return "Media & Storage Access";
    }
  }

  static String get settingsPermissionNotifications {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Izin Notifikasi Sistem";
      case SupportedLanguage.english:
        return "System Notification Permission";
    }
  }

  static String get settingsPermissionInstall {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Pasang Pembaruan (APK)";
      case SupportedLanguage.english:
        return "Install Updates (APK)";
    }
  }

  static String get settingsPermissionGranted {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Aktif";
      case SupportedLanguage.english:
        return "Granted";
    }
  }

  static String get settingsPermissionDenied {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Belum aktif";
      case SupportedLanguage.english:
        return "Not granted";
    }
  }

  static String get settingsPermissionChecking {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Memeriksa...";
      case SupportedLanguage.english:
        return "Checking...";
    }
  }

  static String get settingsSectionEngineStorage {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Penyimpanan & Mesin";
      case SupportedLanguage.english:
        return "Storage & Engine";
    }
  }

  static String get settingsDirectYoutubeTitle {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Ekstraksi YouTube di Perangkat";
      case SupportedLanguage.english:
        return "On-Device YouTube Extraction";
    }
  }

  static String get settingsDirectYoutubeDesc {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Coba ekstraksi langsung di perangkat sebelum fallback ke server";
      case SupportedLanguage.english:
        return "Try local on-device extraction first before falling back to server";
    }
  }

  static String get settingsServerStatusTitle {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Status Server Unduhan";
      case SupportedLanguage.english:
        return "Download Server Status";
    }
  }

  static String get settingsServerChecking {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Memeriksa koneksi...";
      case SupportedLanguage.english:
        return "Checking connection...";
    }
  }

  static String settingsServerOnlineMs(int ms) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Terhubung · $ms ms";
      case SupportedLanguage.english:
        return "Connected · $ms ms";
    }
  }

  static String get settingsServerOffline {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tidak terjangkau";
      case SupportedLanguage.english:
        return "Unreachable";
    }
  }

  static String get settingsServerRecheck {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Cek Ulang";
      case SupportedLanguage.english:
        return "Recheck";
    }
  }

  static String get settingsStorageDownloadsTitle {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "File Unduhan Lokal";
      case SupportedLanguage.english:
        return "Local Downloads";
    }
  }

  static String settingsDownloadsCount(int count) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "$count file";
      case SupportedLanguage.english:
        return "$count file${count == 1 ? '' : 's'}";
    }
  }

  static String get settingsStorageCacheTitle {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Cache & Thumbnail";
      case SupportedLanguage.english:
        return "Cache & Thumbnails";
    }
  }

  static String get settingsStorageScanning {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Menghitung penyimpanan...";
      case SupportedLanguage.english:
        return "Calculating storage...";
    }
  }

  static String get settingsClearCacheTitle {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Bersihkan Cache";
      case SupportedLanguage.english:
        return "Clear Cache";
    }
  }

  static String get settingsClearCacheDesc {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Hapus file sementara dan pratinjau thumbnail";
      case SupportedLanguage.english:
        return "Remove temporary files and cached thumbnails";
    }
  }

  static String settingsClearCacheDone(String freedSize) {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Cache dibersihkan ($freedSize dibebaskan)";
      case SupportedLanguage.english:
        return "Cache cleared ($freedSize freed)";
    }
  }

  static String get settingsClearHistoryTitle {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Hapus Riwayat Unduhan";
      case SupportedLanguage.english:
        return "Clear Download History";
    }
  }

  static String get settingsClearHistoryDesc {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Kosongkan daftar riwayat di tab Unduhan";
      case SupportedLanguage.english:
        return "Clear the history list in the Downloads tab";
    }
  }

  static String get settingsClearHistoryConfirmTitle {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Hapus Riwayat Unduhan?";
      case SupportedLanguage.english:
        return "Clear Download History?";
    }
  }

  static String get settingsClearHistoryConfirmBody {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Daftar riwayat unduhan akan dihapus dari aplikasi.";
      case SupportedLanguage.english:
        return "The download history list will be cleared from the app.";
    }
  }

  static String get settingsClearHistoryDeleteFiles {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Hapus juga file hasil unduhan di perangkat";
      case SupportedLanguage.english:
        return "Also delete downloaded files from this device";
    }
  }

  static String get settingsClearHistoryDone {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Riwayat unduhan dibersihkan";
      case SupportedLanguage.english:
        return "Download history cleared";
    }
  }

  static String get settingsResetTitle {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Reset Pengaturan ke Default";
      case SupportedLanguage.english:
        return "Reset Settings to Default";
    }
  }

  static String get settingsResetDesc {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Kembalikan tema, kualitas, dan opsi unduhan ke awal";
      case SupportedLanguage.english:
        return "Restore theme, quality, and download options to defaults";
    }
  }

  static String get settingsResetConfirmBody {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Semua preferensi tampilan, kualitas default, dan notifikasi akan dikembalikan ke setelan awal. File unduhan tidak dihapus.";
      case SupportedLanguage.english:
        return "All display, default quality, and notification preferences will return to their defaults. Downloaded files are kept.";
    }
  }

  static String get settingsResetDone {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Pengaturan dikembalikan ke default";
      case SupportedLanguage.english:
        return "Settings reset to defaults";
    }
  }

  static String get settingsSectionAbout {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Tentang & Legal";
      case SupportedLanguage.english:
        return "About & Legal";
    }
  }

  static String get settingsShareApp {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Bagikan Aplikasi";
      case SupportedLanguage.english:
        return "Share App";
    }
  }

  static String get settingsShareAppDesc {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Kirim file installer EL-Saver ke perangkat lain";
      case SupportedLanguage.english:
        return "Send the EL-Saver installer to another device";
    }
  }

  static String get settingsCheckingUpdate {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Memeriksa pembaruan...";
      case SupportedLanguage.english:
        return "Checking for updates...";
    }
  }

  static String get settingsCancel {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Batal";
      case SupportedLanguage.english:
        return "Cancel";
    }
  }

  static String get settingsConfirm {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Lanjutkan";
      case SupportedLanguage.english:
        return "Confirm";
    }
  }

  static String get settingsOk {
    switch (_currentLanguage) {
      case SupportedLanguage.indonesian:
        return "Mengerti";
      case SupportedLanguage.english:
        return "Got it";
    }
  }
}
