// Build sonucunu Slack'e yazar; Jenkinsfile bu dosyayı build bitince çağırır. Mesaj gönderilemezse build'in sonucu değişmez.
// extraLines: mesajın başına eklenecek satırlar
def notifyBuild(List extraLines = []) {
    try {
        def wasBroken = currentBuild.previousBuild?.result in ['FAILURE', 'UNSTABLE']
        def style = [
            SUCCESS : [icon: '✅', color: 'good', text: wasBroken ? 'fixed' : 'passed'],
            UNSTABLE: [icon: '⚠️', color: 'warning', text: 'unstable'],
            FAILURE : [icon: '❌', color: 'danger', text: 'failed'],
            ABORTED : [icon: '⏹️', color: '#808080', text: 'aborted']
        ][currentBuild.currentResult]
        def title = "${style.icon} ${env.BRANCH_NAME ?: env.JOB_NAME} #${env.BUILD_NUMBER} ${style.text}"
        // Slack bu üç karakteri özel işaret sayar
        def commit = sh(script: "git log -1 --format='%h  %s' 2> /dev/null || echo unknown", returnStdout: true).trim()
            .replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;')

        def lines = extraLines + [
            "*Commit:* ${commit}",
            "*Duration:* ${currentBuild.durationString.replace(' and counting', '')}"
        ]
        if (env.BUILD_URL) {
            lines << "<${env.BUILD_URL}|Open build>"
        }

        writeFile file: 'slack.json', encoding: 'UTF-8', text: groovy.json.JsonOutput.toJson([
            attachments: [[
                color: style.color,
                title: title,
                fallback: title,
                text: lines.join('\n'),
                mrkdwn_in: ['text'],
                footer: 'Jenkins'
            ]]
        ])
        // Adres curl'e stdin'den verilir, komut satırında görünmez
        withCredentials([string(credentialsId: 'slack-webhook', variable: 'SLACK_WEBHOOK')]) {
            sh '''
                printf 'url = "%s"\n' "$SLACK_WEBHOOK" |
                    curl -sS --fail --max-time 20 --retry 3 --output /dev/null --config - \
                        --header 'Content-Type: application/json' --data @slack.json
            '''
        }
    } catch (err) {
        echo "Slack mesajı gönderilemedi: ${err}"
    }
}

// load komutu dosyadaki fonksiyonlara bu satır sayesinde ulaşır
return this
