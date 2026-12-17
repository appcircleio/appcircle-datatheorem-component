#!/bin/bash

shopt -s nocasematch

DT_UPLOAD_INIT_URL='https://api.securetheorem.com/uploadapi/v1/upload_init'
max_retries=3

# Check required environment variables
validate_inputs() {
    if [ -z "${AC_DT_UPLOAD_API_KEY}" ]
    then
        echo 'Missing input: AC_DT_UPLOAD_API_KEY' >&2
        return 1
    elif [[ ${AC_DT_UPLOAD_API_KEY} =~ APIKey* ]]
    then
        echo 'Variable AC_DT_UPLOAD_API_KEY should not start with "APIKey"' >&2
        return 1
    fi

    if [ -z "${AC_DT_FILE_PATH}" ]
    then
        echo 'Missing input: AC_DT_FILE_PATH' >&2
        return 1
    elif [ ! -f "${AC_DT_FILE_PATH}" ]
    then
        echo 'App binary file not found' >&2
        return 1
    fi
}

# Create a session:
#   - The output on stdout is the HTTP status (200 on success);
#   - The output in the given file is the HTTP response body.
# Usage: request_upload_url <output_file>
request_upload_url() {
    local output_file="$1"
    curl                                                         \
        --data ''                                                \
        --header "Authorization: APIKey ${AC_DT_UPLOAD_API_KEY}" \
        --output "${output_file}"                                \
        --request POST                                           \
        --silent                                                 \
        --write-out '%{http_code}'                               \
        "${DT_UPLOAD_INIT_URL}"
}

# Get the upload URL from a upload_init response body.
# Usage: parse_upload_url <response_file>
parse_upload_url() {
    local response_file="$1"
    jq -r '.upload_url' < "${response_file}"
}

# Perform the upload:
#   - The output on stdout is the HTTP status (200 on success);
#   - The output in the given file is the HTTP response body.
# Usage: upload_build <upload_url> <output_file>
upload_build() {
    local upload_url="$1"
    local output_file="$2"
    curl                                  \
        --form "file=@${AC_DT_FILE_PATH}" \
        --output "${output_file}"         \
        --silent                          \
        --write-out '%{http_code}'        \
        "${upload_url}"
}

# Print a request failure to stderr.
# Usage: report_failure <message> <retry> <http_status> <response_file>
report_failure() {
    local message="$1"
    local retry="$2"
    local http_status="$3"
    local response_file="$4"
    echo "[%s] ${message}" "${retry}" >&2
    echo '[%s] HTTP status was: %s' "${retry}" "${http_status}" >&2
    echo '[%s] HTTP response was:' "${retry}" >&2
    cat "${response_file}" >&2
}

# Run the upload flow with retries.
# Usage: run_upload <temp_file>
run_upload() {
    local tempfile="$1"
    local retry http_status upload_url

    for (( retry = 0; retry < max_retries; retry++ ))
    do
        # Step 1: get the upload URL
        echo 'Generating an unique upload URL'

        http_status="$(request_upload_url "${tempfile}")"

        # If the previous request failed, show an error on stdout, and retry.
        if [ "${http_status}" -ne 200 ]
        then
            report_failure 'Failure while getting the upload URL' "${retry}" "${http_status}" "${tempfile}"
            continue
        fi

        # Get the upload URL from the response
        upload_url=$(parse_upload_url "${tempfile}")
        echo '%s' "${upload_url}"

        # Step 2: upload the app build
        echo 'Uploading app build to Data Theorem'

        http_status="$(upload_build "${upload_url}" "${tempfile}")"

        # If the previous request failed, show an error on stdout, and retry.
        if [ "${http_status}" -ne 200 ]
        then
            report_failure 'Failure while uploading the build' "${retry}" "${http_status}" "${tempfile}"
            continue
        fi

        # On success, break the loop
        break
    done

    if [ "${retry}" -ge "${max_retries}" ]
    then
        echo 'Upload failed after %s attempts' "${max_retries}"
        return 1
    fi
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
    validate_inputs || exit 1

    tempfile="$(mktemp)"
    trap 'rm "${tempfile}"' EXIT

    run_upload "${tempfile}" || exit 1
fi
