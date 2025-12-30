def COLOR_MAP = [
    'SUCCESS': 'good',
    'FAILURE': 'danger',
    'UNSTABLE': 'warning',
    'ABORTED': 'warning'
]

pipeline {
    agent any

    tools {
        git 'Git2.52.0'
    }

    parameters {
        string(name: 'KERNEL_NAME', defaultValue: 'Perf', description: 'Enter kernel name for build')
        string(name: 'KERNEL_SOURCE_URL', defaultValue: 'https://github.com/UdayKumarChunduru/kernel_xiaomi_sm8250_mod', description: 'GitHub kernel source URL')
        string(name: 'TARGET_DEVICE', defaultValue: 'munch', description: 'Target device codename')

        choice(name: 'ROM_TYPE', choices: ['aosp', 'miui', 'oplus'], description: 'Select ROM type')
        choice(name: 'KERNEL_BRANCH', choices: ['android15-lineage22-mod', 'main', 'munch', 'wip-next', 'dev'], description: 'Select kernel branch')

        choice(name: 'CLANG', choices: ['aosp 21', 'aosp 20', 'WeebX Stable 20.0.0git', 'WeebX Stable 19.1.5', 'ZyC Stable 22.0.0git', 'Neutron 19.0.0git'], description: 'Select Clang version')
        booleanParam(name: 'KPM', defaultValue: false, description: 'Enable KPM patch')
        string(name: 'RELEASE_TAG', defaultValue: 'v1.0', description: 'Release tag')
        choice(name: 'KERNEL_TYPE', choices: ['Unofficial', 'Official', 'Beta', 'Stable'], description: 'Kernel build type')
        booleanParam(name: 'RUN_SONARQUBE', defaultValue: true, description: 'Run SonarQube analysis')
        booleanParam(name: 'UPLOAD_TO_NEXUS', defaultValue: true, description: 'Upload artifacts to Nexus')
        booleanParam(name: 'UPLOAD_TO_AWSS3', defaultValue: false, description: 'Upload artifacts to AWS S3 Bucket')
        booleanParam(name: 'SEND_SLACK_NOTIFY', defaultValue: true, description: 'Send Slack notifications')
    }

    environment {
        BUILD_TIMESTAMP = sh(script: 'date "+%Y%m%d%H%M"', returnStdout: true).trim()
        NEXUS_URL = 'localhost:8081'
        NEXUS_REPO = 'kernel-releases'
        SONARQUBE_URL = 'http://localhost:9000'
        SANITIZED_ROM = sh(script: "echo '${params.ROM_TYPE}' | tr '[:upper:]' '[:lower:]'", returnStdout: true).trim()
        SANITIZED_BRANCH = sh(script: "echo '${params.KERNEL_BRANCH}' | sed 's/[^a-zA-Z0-9_]/_/g'", returnStdout: true).trim()
    }

    stages {
        stage('Checkout') {
            steps {
                git branch: 'kernel-compiler', url: 'https://github.com/UdayKumarChunduru/JMSN.git', credentialsId: 'github-creds'
            }
        }

        stage('Setup Environment') {
            steps {
                script {
                    echo "Build Configuration:"
                    echo "  Kernel Name: ${params.KERNEL_NAME}"
                    echo "  Source URL: ${params.KERNEL_SOURCE_URL}"
                    echo "  Target Device: ${params.TARGET_DEVICE}"
                    echo "  ROM Type: ${params.ROM_TYPE}"
                    echo "  Branch: ${params.KERNEL_BRANCH}"
                    echo "  Clang: ${params.CLANG}"

                    dir("${env.WORKSPACE}") {
                        sh '''
                        mkdir -p ${WORKSPACE}/build_outputs
                        mkdir -p ${WORKSPACE}/logs
                        '''
                    }
                }
            }
        }

        stage('Build Kernel') {
            steps {
                script {
                    try {
                        dir("${env.WORKSPACE}") {
                            // Execute build
                            sh """
                            export ROM_TYPE="${params.ROM_TYPE}"
                            export KERNEL_BRANCH="${params.KERNEL_BRANCH}"
                            export KERNEL_NAME="${params.KERNEL_NAME}"
                            export KERNEL_SOURCE_URL="${params.KERNEL_SOURCE_URL}"
                            export TARGET_DEVICE="${params.TARGET_DEVICE}"
                            export CLANG="${params.CLANG}"
                            export KPM="${params.KPM}"
                            export RELEASE_TAG="${params.RELEASE_TAG}"
                            export KERNEL_TYPE="${params.KERNEL_TYPE}"
                            export BUILD_TIMESTAMP="${env.BUILD_TIMESTAMP}"
                            export BUILD_NUMBER="${env.BUILD_NUMBER}"
                            export WORKSPACE="${env.WORKSPACE}"

                            chmod +x ${WORKSPACE}/jenkins-kernel-build.sh
                            bash ${WORKSPACE}/jenkins-kernel-build.sh 2>&1 | tee ${WORKSPACE}/logs/build.log
                            """
                        }
                        env.BUILD_KERNEL_SUCCESS = 'true'
                    } catch (err) {
                        env.BUILD_KERNEL_SUCCESS = 'false'
                        error("Build Kernel failed!")
                    }
                }
            }
        }

        stage('Post-Build') {
            steps {
                script {
                    dir("${env.WORKSPACE}") {
                        // Check for artifacts
                        def artifacts = findFiles(glob: "build_outputs/${BUILD_NUMBER}/*.zip")
                        env.ARTIFACT_COUNT = artifacts.size()

                        if (artifacts.size() > 0) {
                            echo "Found ${artifacts.size()} artifacts"
                            archiveArtifacts artifacts: "build_outputs/${BUILD_NUMBER}/*.zip", fingerprint: true
                        } else {
                            echo "No artifacts found"
                        }
                    }
                }
            }
        }

        stage('SonarQube') {
            when {
                expression { params.RUN_SONARQUBE == true }
            }
            steps {
                script {
                    dir("${env.WORKSPACE}/build_${SANITIZED_ROM}_${SANITIZED_BRANCH}/kernel_source_${BUILD_NUMBER}") {

                        def scannerHome = tool name: 'SonarQube-Scanner', type: 'hudson.plugins.sonar.SonarRunnerInstallation'

                        withSonarQubeEnv('sonarserver') {
                            sh """
                                ${scannerHome}/bin/sonar-scanner \
                                -Dsonar.projectKey=${params.KERNEL_NAME}_${params.KERNEL_BRANCH} \
                                -Dsonar.projectName="${params.KERNEL_NAME} Kernel" \
                                -Dsonar.projectVersion=${params.RELEASE_TAG}-${env.BUILD_NUMBER} \
                                -Dsonar.sources=. \
                                -Dsonar.python.version=3 \
                                -Dsonar.scm.provider=git \
                                -Dsonar.host.url=${SONARQUBE_URL}
                            """
                        }
                    }
                }
            }
        }

        stage('Nexus Upload') {
            when {
                allOf {
                    expression { params.UPLOAD_TO_NEXUS == true && env.ARTIFACT_COUNT.toInteger() > 0 }
                    expression { env.BUILD_KERNEL_SUCCESS == 'true' }
                }
            }

            steps {
                script {
                    dir("${env.WORKSPACE}/build_outputs/${BUILD_NUMBER}") {
                        def artifacts = findFiles(glob: '*.zip')
                        if (artifacts.length == 0) {
                            error "No artifacts found in to upload!"
                        }

                        artifacts.each { artifact ->

                            def kernelType = artifact.name.tokenize('-')[0].toLowerCase()
                            def baseName = artifact.name.replaceAll(/\.zip$/, "")
                            def nexusVersion = "${params.RELEASE_TAG}-${env.BUILD_NUMBER}-${kernelType}"

                            nexusArtifactUploader(
                                nexusVersion: 'nexus3',
                                protocol: 'http',
                                nexusUrl: env.NEXUS_URL,
                                repository: env.NEXUS_REPO,
                                groupId: "com.kernel.${kernelType}",
                                version: nexusVersion,
                                credentialsId: 'nexus-user',
                                artifacts: [
                                    [
                                        artifactId: baseName.toLowerCase(),
                                        file: artifact.name,
                                        type: 'zip'
                                    ]
                                ]
                            )
                            echo "Uploaded: ${artifact.name} to ${kernelType}/ as ${baseName.toLowerCase()}-${nexusVersion}.zip"
                        }
                    }
                }
            }
        }

        stage('Upload to AWS S3') {
            when {
                allOf {
                    expression { params.UPLOAD_TO_AWSS3 == true && env.ARTIFACT_COUNT.toInteger() > 0 }
                    expression { env.BUILD_KERNEL_SUCCESS == 'true' }
                }
            }

            steps {
                script {
                    def s3BucketName = 'jenkins-kernel-artifacts-uday'
                    def s3BucketRegion = 'us-east-1'

                    dir("${env.WORKSPACE}/build_outputs/${BUILD_NUMBER}") {
                        def artifacts = findFiles(glob: '*.zip')

                        artifacts.each { artifact ->
                            echo "Uploading ${artifact.name} to S3 bucket: ${s3BucketName}"

                            withAWS(credentials: 'aws-s3-upload-creds', region: s3BucketRegion) {
                                s3Upload(
                                    file: artifact.path,
                                    bucket: s3BucketName,
                                    path: "kernels/${params.KERNEL_NAME}/${params.TARGET_DEVICE}/${artifact.name}"
                                )
                            }
                            echo "Successfully uploaded ${artifact.name} to S3."
                        }
                    }
                }
            }
        }
    }

    post {
        always {
            script {
                if (params.SEND_SLACK_NOTIFY) {
                    slackSend(
                        channel: '#kernel-builds',
                        color: COLOR_MAP.get(currentBuild.currentResult, 'warning'),
                        message: """*${currentBuild.currentResult}:* Kernel Build
    *Job:* ${env.JOB_NAME}
    *Build:* #${env.BUILD_NUMBER}
    *URL:* <${env.BUILD_URL}|Open Build>
    """,
                        failOnError: false
                    )
                }
            }
        }
    }
}
