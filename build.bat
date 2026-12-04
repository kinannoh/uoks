@echo off
chcp 65001 >nul
echo ===== بناء برنامج متابعة الطلاب =====
where flutter >nul 2>nul || (echo Flutter غير مثبت أو غير موجود في PATH & pause & exit /b 1)

if not exist windows (
  echo إنشاء ملفات Windows لأول مرة...
  call flutter create --platforms=windows --project-name uok_students .
  if errorlevel 1 (echo فشل & pause & exit /b 1)
)
call flutter config --enable-windows-desktop
call flutter pub get
if errorlevel 1 (echo فشل pub get & pause & exit /b 1)
call flutter build windows --release
if errorlevel 1 (echo فشل البناء & pause & exit /b 1)

echo.
echo تم البناء: build\windows\x64\runner\Release\uok_students.exe
where iscc >nul 2>nul && (
  echo إنشاء المثبّت...
  iscc installer\installer.iss
  echo المثبّت: installer\Output\UOK_Setup.exe
) || (
  echo لإنشاء ملف تثبيت: ثبّت Inno Setup ثم شغّل iscc installer\installer.iss
)
pause
