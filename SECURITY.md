# Reporting a security issue

**If Skydive may still be listening, choose Session → Stop Voice in Skydive and verify its microphone indicator.** Turn off DiveKey’s **AirPods controls** to prevent another gesture from starting voice. If Controls shows **Waiting for your AirPods** or **Paused**, turning off the switch also keeps the controls off when they could return. Stopping voice allows the current task to continue. To cancel that task, use Skydive’s own Stop control.

Leave **Settings → Task time limit** unchecked to let tasks finish. The limit is off by default. If enabled, it can interrupt unfinished work after DiveKey confirms voice is off. Unchecking the box cancels a pending timer. Disarming AirPods alone leaves the timer running. If DiveKey reports an unconfirmed task stop, check the current task directly in Skydive.

Report suspected unauthorized voice activation, unintended Accessibility actions, disclosure of private information or compromised builds privately. On GitHub, use **Security and quality → Report a vulnerability** when available. If that option is missing, open a blank issue asking only for a private reporting channel. Withhold the details until you have one. See [GitHub’s private reporting guide](https://docs.github.com/en/code-security/how-tos/report-and-fix-vulnerabilities/report-privately).

Include the affected version or commit, macOS version, relevant control settings, what happened and the potential impact. Use a minimal synthetic example where possible. There is no need to activate live voice to file a report.

Keep credentials, recordings, screenshots, private paths, device identifiers and raw system or Bluetooth logs out of the report. If you exposed a credential, revoke or rotate it promptly. See [GitHub’s guidance on secret alerts](https://docs.github.com/en/code-security/concepts/secret-security/secret-scanning#secret-scanning-alerts-and-remediation).
