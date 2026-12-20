pipeline {
    agent any

    options {
        buildDiscarder(logRotator(numToKeepStr: '20', artifactNumToKeepStr: '10'))
        disableConcurrentBuilds()
        timeout(time: 30, unit: 'MINUTES')
        timestamps()
    }

    triggers {
        githubPush()
    }

    environment {
        REGISTRY         = 'ghcr.io'
        REPO_OWNER       = 'vikashdharsan245-byte'
        GITHUB_USERNAME  = 'vikashdharsan245-byte'
        IMAGE_PREFIX     = "${REGISTRY}/${REPO_OWNER}/orbit-beacon"
        DEPLOY_BRANCH    = 'main'
        TRIVY_CACHE_DIR  = "${WORKSPACE}/.trivy-cache"
    }

    stages {
        stage('Checkout & Metadata') {
            options {
                timeout(time: 3, unit: 'MINUTES')
            }
            steps {
                checkout scm
                script {
                    env.DEPLOY_COMPLETED = 'false'
                    env.COMMIT_SHA = sh(script: 'git rev-parse HEAD', returnStdout: true).trim()
                    env.SHORT_SHA  = sh(script: 'git rev-parse --short=8 HEAD', returnStdout: true).trim()
                    env.BUILD_TIME = sh(script: 'date -u +"%Y-%m-%dT%H:%M:%SZ"', returnStdout: true).trim()
                    env.API_IMAGE      = "${env.IMAGE_PREFIX}-api:${env.COMMIT_SHA}"
                    env.WORKER_IMAGE   = "${env.IMAGE_PREFIX}-worker:${env.COMMIT_SHA}"
                    env.FRONTEND_IMAGE = "${env.IMAGE_PREFIX}-frontend:${env.COMMIT_SHA}"
                    env.NGINX_IMAGE    = "${env.IMAGE_PREFIX}-nginx:${env.COMMIT_SHA}"
                }
                echo "Building commit ${env.COMMIT_SHA} at ${env.BUILD_TIME} for ${env.GITHUB_USERNAME}"
            }
        }

        stage('Lint & Test') {
            options {
                timeout(time: 10, unit: 'MINUTES')
            }
            steps {
                sh 'chmod +x scripts/*.sh'
                sh './scripts/lint.sh'
            }
        }

        stage('Secret Scan') {
            options {
                timeout(time: 5, unit: 'MINUTES')
            }
            steps {
                sh '''#!/usr/bin/env bash
                    set -euo pipefail
                    if command -v gitleaks >/dev/null 2>&1; then
                        gitleaks detect --source . --config .gitleaks.toml --redact --report-format json --report-path gitleaks-report.json --exit-code 1
                    else
                        docker run --rm -v "${WORKSPACE}:/repo:ro" zricethezav/gitleaks:v8.21.2 \
                            detect --source /repo --config /repo/.gitleaks.toml --redact --exit-code 1
                    fi
                '''
            }
            post {
                always {
                    archiveArtifacts artifacts: 'gitleaks-report.json', allowEmptyArchive: true
                }
            }
        }

        stage('Build Docker Images') {
            options {
                timeout(time: 10, unit: 'MINUTES')
            }
            steps {
                sh '''#!/usr/bin/env bash
                    set -euo pipefail
                    docker build \
                        --build-arg COMMIT_SHA="${COMMIT_SHA}" \
                        --build-arg BUILD_TIME="${BUILD_TIME}" \
                        --build-arg GITHUB_USERNAME="${GITHUB_USERNAME}" \
                        -t "${API_IMAGE}" \
                        -t "${IMAGE_PREFIX}-api:${SHORT_SHA}" \
                        ./services/api

                    docker build \
                        -t "${WORKER_IMAGE}" \
                        -t "${IMAGE_PREFIX}-worker:${SHORT_SHA}" \
                        ./services/worker

                    docker build \
                        --build-arg API_BASE_URL="/api" \
                        -t "${FRONTEND_IMAGE}" \
                        -t "${IMAGE_PREFIX}-frontend:${SHORT_SHA}" \
                        ./services/frontend

                    docker build \
                        -t "${NGINX_IMAGE}" \
                        -t "${IMAGE_PREFIX}-nginx:${SHORT_SHA}" \
                        ./nginx

                    docker pull postgres:16.4-alpine
                    docker pull redis:7.2.5-alpine
                    ./scripts/check-image-sizes.sh
                '''
            }
        }

        stage('Vulnerability Scan (Trivy)') {
            options {
                timeout(time: 10, unit: 'MINUTES')
            }
            steps {
                sh '''#!/usr/bin/env bash
                    set -euo pipefail
                    mkdir -p "${TRIVY_CACHE_DIR}" trivy-reports
                    scan_image() {
                        local name="$1"
                        local img="$2"
                        echo "Scanning ${img}..."
                        if command -v trivy >/dev/null 2>&1; then
                            trivy image --cache-dir "${TRIVY_CACHE_DIR}" --severity HIGH,CRITICAL --exit-code 1 --no-progress --format table -o "trivy-reports/${name}.txt" "${img}"
                        else
                            docker run --rm \
                                -v /var/run/docker.sock:/var/run/docker.sock \
                                -v "${TRIVY_CACHE_DIR}:/root/.cache/trivy" \
                                aquasec/trivy:0.58.1 image \
                                --severity HIGH,CRITICAL --exit-code 1 --no-progress "${img}" | tee "trivy-reports/${name}.txt"
                        fi
                    }
                    scan_image api "${API_IMAGE}"
                    scan_image worker "${WORKER_IMAGE}"
                    scan_image frontend "${FRONTEND_IMAGE}"
                    scan_image nginx "${NGINX_IMAGE}"
                    scan_image postgres "postgres:16.4-alpine"
                    scan_image redis "redis:7.2.5-alpine"
                '''
            }
            post {
                always {
                    archiveArtifacts artifacts: 'trivy-reports/*.txt', allowEmptyArchive: true
                }
            }
        }

        stage('Push to Registry (GHCR)') {
            when {
                branch 'main'
            }
            options {
                timeout(time: 5, unit: 'MINUTES')
            }
            steps {
                withCredentials([usernamePassword(credentialsId: 'ghcr-credentials', usernameVariable: 'GHCR_USER', passwordVariable: 'GHCR_PASS')]) {
                    sh '''#!/usr/bin/env bash
                        set -euo pipefail
                        echo "${GHCR_PASS}" | docker login "${REGISTRY}" -u "${GHCR_USER}" --password-stdin
                        for svc in api worker frontend nginx; do
                            docker push "${IMAGE_PREFIX}-${svc}:${COMMIT_SHA}"
                            docker push "${IMAGE_PREFIX}-${svc}:${SHORT_SHA}"
                        done
                        docker logout "${REGISTRY}"
                    '''
                }
            }
        }

        stage('Deploy to Cloud VM (Blue-Green over SSH)') {
            when {
                branch 'main'
            }
            options {
                timeout(time: 10, unit: 'MINUTES')
            }
            steps {
                withCredentials([
                    string(credentialsId: 'deploy-vm-host', variable: 'VM_HOST'),
                    string(credentialsId: 'deploy-vm-user', variable: 'VM_USER'),
                    string(credentialsId: 'deploy-known-hosts', variable: 'VM_KNOWN_HOSTS'),
                    string(credentialsId: 'deploy-app-url', variable: 'APP_URL'),
                    usernamePassword(credentialsId: 'ghcr-credentials', usernameVariable: 'GHCR_USER', passwordVariable: 'GHCR_PASS')
                ]) {
                    sshagent(credentials: ['deploy-ssh-key']) {
                        sh '''#!/usr/bin/env bash
                            set -euo pipefail
                            mkdir -p ~/.ssh
                            chmod 700 ~/.ssh
                            printf '%s\n' "${VM_KNOWN_HOSTS}" > ~/.ssh/known_hosts
                            chmod 600 ~/.ssh/known_hosts

                            ssh -o StrictHostKeyChecking=yes -o UserKnownHostsFile=~/.ssh/known_hosts "${VM_USER}@${VM_HOST}" \
                                "cd /opt/orbit-beacon && \
                                 echo '${GHCR_PASS}' | docker login ${REGISTRY} -u '${GHCR_USER}' --password-stdin && \
                                 IMAGE_TAG=${COMMIT_SHA} IMAGE_PREFIX=${IMAGE_PREFIX} PUBLIC_URL=${APP_URL} ./scripts/deploy-blue-green.sh && \
                                 docker logout ${REGISTRY}"
                        '''
                    }
                }
                script {
                    env.DEPLOY_COMPLETED = 'true'
                }
            }
        }

        stage('Post-Deploy Smoke Test') {
            when {
                branch 'main'
            }
            options {
                timeout(time: 5, unit: 'MINUTES')
            }
            steps {
                withCredentials([string(credentialsId: 'deploy-app-url', variable: 'APP_URL')]) {
                    sh '''#!/usr/bin/env bash
                        set -euo pipefail
                        EXPECTED_COMMIT="${COMMIT_SHA}" EXPECTED_USER="${GITHUB_USERNAME}" ./scripts/smoke-test.sh "${APP_URL}"
                    '''
                }
            }
        }
    }

    post {
        failure {
            script {
                if (env.BRANCH_NAME == 'main' && env.DEPLOY_COMPLETED == 'true') {
                    echo "Post-deploy verification failed on main; rolling back to previous healthy deployment..."
                    withCredentials([
                        string(credentialsId: 'deploy-vm-host', variable: 'VM_HOST'),
                        string(credentialsId: 'deploy-vm-user', variable: 'VM_USER'),
                        string(credentialsId: 'deploy-known-hosts', variable: 'VM_KNOWN_HOSTS')
                    ]) {
                        sshagent(credentials: ['deploy-ssh-key']) {
                            sh '''#!/usr/bin/env bash
                                set +e
                                mkdir -p ~/.ssh && chmod 700 ~/.ssh
                                printf '%s\n' "${VM_KNOWN_HOSTS}" > ~/.ssh/known_hosts
                                chmod 600 ~/.ssh/known_hosts
                                ssh -o StrictHostKeyChecking=yes -o UserKnownHostsFile=~/.ssh/known_hosts "${VM_USER}@${VM_HOST}" \
                                    "cd /opt/orbit-beacon && ./scripts/deploy-blue-green.sh --rollback" || true
                            '''
                        }
                    }
                }
            }
        }
        always {
            cleanWs()
        }
    }
}
