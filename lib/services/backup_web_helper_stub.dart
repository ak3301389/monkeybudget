// Заглушка для платформ, отличных от Web.
// Скачивание бэкапа в браузере здесь не поддерживается.
Future<bool> downloadBackupInBrowser(String json, String fileName) async {
  return false;
}
