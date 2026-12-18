#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

MAIN_SH="${BATS_TEST_DIRNAME}/../main.sh"

setup() {
    # Load function definitions only; the guarded step body does not run.
    # shellcheck source=../main.sh
    source "${MAIN_SH}"

    export AC_DT_UPLOAD_API_KEY='test-key'
    export AC_DT_FILE_PATH="${BATS_TEST_TMPDIR}/app.ipa"
    echo 'binary' > "${AC_DT_FILE_PATH}"

    RESPONSE_FILE="${BATS_TEST_TMPDIR}/response"
    : > "${RESPONSE_FILE}"
    CURL_ARGS_FILE="${BATS_TEST_TMPDIR}/curl_args"

    # Stub curl: record each argument on its own line, print a fake HTTP status.
    curl() {
        printf '%s\n' "$@" > "${CURL_ARGS_FILE}"
        echo "${CURL_STUB_STATUS:-200}"
    }
}

# --- loading ---------------------------------------------------------------

@test "main.sh can be sourced without running the step" {
    run bash -c "source '${MAIN_SH}' && echo loaded"
    [ "$status" -eq 0 ]
    [ "$output" = "loaded" ]
}

# --- validate_inputs -------------------------------------------------------

@test "validate_inputs: succeeds with valid key and existing file" {
    run validate_inputs
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "validate_inputs: fails when key starts with APIKey" {
    AC_DT_UPLOAD_API_KEY='APIKey abc'
    run --separate-stderr validate_inputs
    [ "$status" -ne 0 ]
    [ "$stderr" = 'Variable AC_DT_UPLOAD_API_KEY should not start with "APIKey"' ]
}

@test "validate_inputs: APIKey prefix check is case-insensitive" {
    AC_DT_UPLOAD_API_KEY='apikey abc'
    run validate_inputs
    [ "$status" -ne 0 ]
}

@test "validate_inputs: fails when file does not exist" {
    AC_DT_FILE_PATH="${BATS_TEST_TMPDIR}/missing.ipa"
    run --separate-stderr validate_inputs
    [ "$status" -ne 0 ]
    [ "$stderr" = 'App binary file not found' ]
}

@test "validate_inputs: fails when file path is a directory" {
    AC_DT_FILE_PATH="${BATS_TEST_TMPDIR}"
    run --separate-stderr validate_inputs
    [ "$status" -ne 0 ]
    [ "$stderr" = 'App binary file not found' ]
}

# --- environment validation via the script entry point ---------------------

@test "main.sh: fails when AC_DT_UPLOAD_API_KEY is missing" {
    unset AC_DT_UPLOAD_API_KEY
    run --separate-stderr bash "${MAIN_SH}"
    [ "$status" -ne 0 ]
    [ "$stderr" = 'Missing input: AC_DT_UPLOAD_API_KEY' ]
}

@test "main.sh: fails when AC_DT_UPLOAD_API_KEY is empty" {
    export AC_DT_UPLOAD_API_KEY=''
    run --separate-stderr bash "${MAIN_SH}"
    [ "$status" -ne 0 ]
    [ "$stderr" = 'Missing input: AC_DT_UPLOAD_API_KEY' ]
}

@test "main.sh: fails when AC_DT_FILE_PATH is missing" {
    unset AC_DT_FILE_PATH
    run --separate-stderr bash "${MAIN_SH}"
    [ "$status" -ne 0 ]
    [ "$stderr" = 'Missing input: AC_DT_FILE_PATH' ]
}

@test "main.sh: fails when AC_DT_FILE_PATH is empty" {
    export AC_DT_FILE_PATH=''
    run --separate-stderr bash "${MAIN_SH}"
    [ "$status" -ne 0 ]
    [ "$stderr" = 'Missing input: AC_DT_FILE_PATH' ]
}

# --- request_upload_url ----------------------------------------------------

@test "request_upload_url: composes the upload_init curl command" {
    run request_upload_url "${RESPONSE_FILE}"
    [ "$status" -eq 0 ]
    [ "$output" = "200" ]

    expected="--data

--header
Authorization: APIKey test-key
--output
${RESPONSE_FILE}
--request
POST
--silent
--write-out
%{http_code}
https://api.securetheorem.com/uploadapi/v1/upload_init"
    [ "$(cat "${CURL_ARGS_FILE}")" = "${expected}" ]
}

@test "request_upload_url: passes through a non-200 status" {
    CURL_STUB_STATUS=401
    run request_upload_url "${RESPONSE_FILE}"
    [ "$output" = "401" ]
}

@test "request_upload_url: propagates curl failure" {
    curl() { return 7; }
    run request_upload_url "${RESPONSE_FILE}"
    [ "$status" -ne 0 ]
}

# --- upload_build ----------------------------------------------------------

@test "upload_build: composes the upload curl command" {
    run upload_build 'https://upload.example.test/abc' "${RESPONSE_FILE}"
    [ "$status" -eq 0 ]
    [ "$output" = "200" ]

    expected="--form
file=@${AC_DT_FILE_PATH}
--output
${RESPONSE_FILE}
--silent
--write-out
%{http_code}
https://upload.example.test/abc"
    [ "$(cat "${CURL_ARGS_FILE}")" = "${expected}" ]
}

@test "upload_build: empty upload URL is passed as an empty argument" {
    run upload_build '' "${RESPONSE_FILE}"
    [ "$(tail -n 1 "${CURL_ARGS_FILE}")" = "" ]
}

@test "upload_build: propagates curl failure" {
    curl() { return 6; }
    run upload_build 'https://upload.example.test/abc' "${RESPONSE_FILE}"
    [ "$status" -ne 0 ]
}

# --- parse_upload_url ------------------------------------------------------

@test "parse_upload_url: extracts upload_url from the response" {
    echo '{"upload_url":"https://upload.example.test/abc"}' > "${RESPONSE_FILE}"
    run parse_upload_url "${RESPONSE_FILE}"
    [ "$status" -eq 0 ]
    [ "$output" = "https://upload.example.test/abc" ]
}

@test "parse_upload_url: prints null when upload_url is absent" {
    echo '{}' > "${RESPONSE_FILE}"
    run parse_upload_url "${RESPONSE_FILE}"
    [ "$status" -eq 0 ]
    [ "$output" = "null" ]
}

@test "parse_upload_url: fails on an invalid JSON body" {
    echo 'not json' > "${RESPONSE_FILE}"
    run parse_upload_url "${RESPONSE_FILE}"
    [ "$status" -ne 0 ]
}

# --- report_failure --------------------------------------------------------

@test "report_failure: prints message, status and response body to stderr" {
    echo 'body' > "${RESPONSE_FILE}"
    run --separate-stderr report_failure 'Failure while uploading the build' 1 500 "${RESPONSE_FILE}"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    [ "${stderr_lines[0]}" = '[%s] Failure while uploading the build 1' ]
    [ "${stderr_lines[1]}" = '[%s] HTTP status was: %s 1 500' ]
    [ "${stderr_lines[2]}" = '[%s] HTTP response was: 1' ]
    [ "${stderr_lines[3]}" = 'body' ]
}

@test "report_failure: fails when the response file is missing" {
    run report_failure 'msg' 0 500 "${BATS_TEST_TMPDIR}/missing"
    [ "$status" -ne 0 ]
}

# --- run_upload ------------------------------------------------------------

@test "run_upload: succeeds on the first attempt" {
    request_upload_url() { echo 200; }
    parse_upload_url() { echo 'https://upload.example.test/abc'; }
    upload_build() { echo "$1" > "${BATS_TEST_TMPDIR}/uploaded_to"; echo 200; }

    run --separate-stderr run_upload "${RESPONSE_FILE}"
    [ "$status" -eq 0 ]
    [ "$(cat "${BATS_TEST_TMPDIR}/uploaded_to")" = 'https://upload.example.test/abc' ]
    [ "${lines[0]}" = 'Generating an unique upload URL' ]
    [ "${lines[2]}" = 'Uploading app build to Data Theorem' ]
    [ -z "$stderr" ]
}

@test "run_upload: retries after an upload_init failure and then succeeds" {
    request_upload_url() {
        local n_file="${BATS_TEST_TMPDIR}/init_calls"
        local n=$(( $(cat "${n_file}" 2>/dev/null || echo 0) + 1 ))
        echo "${n}" > "${n_file}"
        if [ "${n}" -eq 1 ]; then echo 500; else echo 200; fi
    }
    parse_upload_url() { echo 'https://upload.example.test/abc'; }
    upload_build() { echo 200; }

    run --separate-stderr run_upload "${RESPONSE_FILE}"
    [ "$status" -eq 0 ]
    [ "$(cat "${BATS_TEST_TMPDIR}/init_calls")" -eq 2 ]
    [ "${stderr_lines[0]}" = '[%s] Failure while getting the upload URL 0' ]
}

@test "run_upload: fails after max retries when upload_init keeps failing" {
    request_upload_url() { echo x >> "${BATS_TEST_TMPDIR}/init_calls"; echo 500; }
    upload_build() { echo 'should not be called' >&2; return 1; }

    run --separate-stderr run_upload "${RESPONSE_FILE}"
    [ "$status" -ne 0 ]
    [ "$(wc -l < "${BATS_TEST_TMPDIR}/init_calls" | tr -d ' ')" -eq 3 ]
    [ "${lines[${#lines[@]}-1]}" = 'Upload failed after %s attempts 3' ]
}

@test "run_upload: fails after max retries when the upload keeps failing" {
    request_upload_url() { echo 200; }
    parse_upload_url() { echo 'https://upload.example.test/abc'; }
    upload_build() { echo x >> "${BATS_TEST_TMPDIR}/upload_calls"; echo 503; }

    run --separate-stderr run_upload "${RESPONSE_FILE}"
    [ "$status" -ne 0 ]
    [ "$(wc -l < "${BATS_TEST_TMPDIR}/upload_calls" | tr -d ' ')" -eq 3 ]
    [ "${stderr_lines[0]}" = '[%s] Failure while uploading the build 0' ]
}
