@echo off
rem Run with CALL from CMD 3. No SETLOCAL: the selected run must reach the caller.
rem Clear the prior selection first; a failed lookup must not reuse an old run.
set "EFRPS_SHARED_RUN="
if not defined EFRPS_PYTHON (
  echo FAIL EFRPS_PYTHON_not_set 1>&2
  exit /b 2
)
if not defined EFRPS_PATIENT_UID (
  echo FAIL EFRPS_PATIENT_UID_not_set 1>&2
  exit /b 2
)
pushd "%~dp0.."
if errorlevel 1 exit /b 2
rem The trusted inspector emits one validated lowercase hex run, or no stdout.
for /f "delims=" %%R in ('""%EFRPS_PYTHON%" -m ai.verification.inspect_patient_session --patient-uid "%EFRPS_PATIENT_UID%" --run-id-only"') do set "EFRPS_SHARED_RUN=%%R"
popd
if not defined EFRPS_SHARED_RUN (
  echo FAIL current_run_not_selected 1>&2
  exit /b 2
)
echo EFRPS_SHARED_RUN=%EFRPS_SHARED_RUN%
exit /b 0
