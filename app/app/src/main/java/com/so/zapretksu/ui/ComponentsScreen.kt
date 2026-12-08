package com.so.zapretksu.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.Build
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.List
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp
import com.so.zapretksu.ZapretCtl
import kotlinx.coroutines.launch

private data class Component(
    val target: String,
    val title: String,
    val note: String,
    val icon: ImageVector
)

private val COMPONENTS = listOf(
    Component("nfqws1", "zapret 1 engine", "nfqws, runs the zapret 1 strategies", Icons.Filled.Build),
    Component("strategies", "Flowseal strategies", "Zapret 1 (tag 1.10.4) and zapret 2 (main) strategies, lists and Lua scripts", Icons.Filled.Edit),
    Component("nfqws2", "zapret 2 engine", "nfqws2, runs Flowseal zapret 2 strategies", Icons.Filled.Build),
    Component("dnscrypt", "dnscrypt-proxy", "Encrypted DNS (DoH) proxy", Icons.Filled.Lock),
    Component("tgws", "tg-ws-proxy", "Telegram WebSocket proxy", Icons.AutoMirrored.Filled.Send)
)

private enum class CompState(val label: String) {
    Updating("Updating"),
    Queued("Queued"),
    Failed("Failed"),
    NotInstalled("Not installed"),
    UpdateAvailable("Update available"),
    UpToDate("Up to date"),
    Installed("Installed")
}

private fun stateOf(item: String, installed: String, latest: String): CompState = when {
    item == "running" -> CompState.Updating
    item == "queued" -> CompState.Queued
    item == "failed" -> CompState.Failed
    installed.isBlank() -> CompState.NotInstalled
    latest.isBlank() || latest == "unknown" -> CompState.Installed
    latest == installed -> CompState.UpToDate
    else -> CompState.UpdateAvailable
}

private fun ageText(checked: String): String {
    val t = checked.toLongOrNull() ?: return "Not checked yet"
    val s = System.currentTimeMillis() / 1000 - t
    return when {
        s < 60 -> "Checked just now"
        s < 3600 -> "Checked ${s / 60} min ago"
        s < 86400 -> "Checked ${s / 3600} h ago"
        else -> "Checked ${s / 86400} d ago"
    }
}

private fun lastRunText(job: String, ok: Int, failed: Int): String = when (job) {
    "ok" -> "Last update: $ok updated"
    "partial" -> "Last update: $ok updated, $failed failed"
    "failed" -> "Last update failed"
    "cancelled" -> "Last update was cancelled"
    else -> ""
}

@Composable
fun ComponentsScreen() {
    val scope = rememberCoroutineScope()
    var installed by remember { mutableStateOf<Map<String, String>>(emptyMap()) }
    var latest by remember { mutableStateOf<Map<String, String>>(emptyMap()) }
    var checking by remember { mutableStateOf(false) }
    var msg by remember { mutableStateOf("") }
    var confirm by remember { mutableStateOf<Component?>(null) }
    var ipsetConfirm by remember { mutableStateOf(false) }
    var ipsetBusy by remember { mutableStateOf(false) }

    val snap = LocalSnapshot.current?.value
    val update = snap?.update.orEmpty()
    val jobState = update["update_state"].orEmpty()
    val running = jobState == "running"
    val current = update["update_current"].orEmpty()

    fun check() {
        scope.launch {
            checking = true
            latest = ZapretCtl.latestVersions()
            checking = false
        }
    }

    LaunchedEffect(Unit) { check() }
    LaunchedEffect(running) { installed = ZapretCtl.installedVersions() }

    fun installedOf(target: String): String {
        val own = installed["installed_$target"].orEmpty()
        if (target != "strategies") return own
        val z1 = installed["installed_strategies1"].orEmpty()
        return if (own.isBlank() || z1.isBlank()) "" else "$z1 / $own"
    }

    fun latestOf(target: String): String {
        val own = latest["latest_$target"].orEmpty()
        if (target != "strategies") return own
        val z1 = latest["latest_strategies1"].orEmpty()
        return if (own.isBlank() || own == "unknown" || z1.isBlank()) own else "$z1 / $own"
    }

    val itemStates = COMPONENTS.map { c ->
        stateOf(update["item_${c.target}"].orEmpty(), installedOf(c.target), latestOf(c.target))
    }
    val okCount = COMPONENTS.count { update["item_${it.target}"] == "ok" }
    val failCount = COMPONENTS.count { update["item_${it.target}"] == "failed" }
    val lastText = if (running) "" else lastRunText(jobState, okCount, failCount)

    Page {
        AppCard(Modifier.fillMaxWidth()) {
            Text("Components", style = MaterialTheme.typography.titleLarge)
            Text(
                if (checking) "Checking GitHub…" else ageText(latest["latest_checked"].orEmpty()),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedButton(enabled = !checking && !running, onClick = { check() }) {
                    Text(if (checking) "Checking…" else "Check")
                }
                FilledTonalButton(
                    enabled = !running && !checking,
                    onClick = { scope.launch { msg = ZapretCtl.update("all").text } }
                ) { Text("Update all") }
            }
        }

        if (running) {
            AppCard(Modifier.fillMaxWidth()) {
                Text(
                    if (current.isBlank()) "Updating" else "Updating ${current}",
                    style = MaterialTheme.typography.titleSmall
                )
                LinearProgressIndicator(Modifier.fillMaxWidth())
                OutlinedButton(
                    onClick = { scope.launch { msg = ZapretCtl.updateCancel().text } },
                    modifier = Modifier.fillMaxWidth()
                ) { Text("Cancel") }
            }
        } else if (lastText.isNotBlank()) {
            Text(
                lastText,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }

        COMPONENTS.forEachIndexed { i, c ->
            ComponentRow(
                c = c,
                state = itemStates[i],
                installed = installedOf(c.target),
                latest = latestOf(c.target),
                failure = update["item_${c.target}_msg"].orEmpty(),
                enabled = !running && !checking,
                onUninstall = { confirm = c }
            ) {
                scope.launch { msg = ZapretCtl.update(c.target).text }
            }
            if (c.target == "strategies") {
                IpsetCard(busy = ipsetBusy, enabled = !running && !checking && !ipsetBusy) { ipsetConfirm = true }
            }
        }
        if (ipsetConfirm) {
            AlertDialog(
                onDismissRequest = { ipsetConfirm = false },
                title = { Text("Update IPSet lists?") },
                text = { Text("Replace ipset-all.txt for zapret 1 and zapret 2 with the repository version. The zapret 1 mode becomes loaded.") },
                confirmButton = {
                    TextButton(onClick = {
                        ipsetConfirm = false
                        ipsetBusy = true
                        scope.launch {
                            msg = ZapretCtl.ipsetUpdate().text
                            ipsetBusy = false
                        }
                    }) { Text("Update") }
                },
                dismissButton = { TextButton(onClick = { ipsetConfirm = false }) { Text("Cancel") } }
            )
        }
        confirm?.let { c ->
            AlertDialog(
                onDismissRequest = { confirm = null },
                title = { Text("Uninstall ${c.title}?") },
                text = { Text(uninstallNote(c.target)) },
                confirmButton = {
                    TextButton(onClick = {
                        val target = c.target
                        confirm = null
                        scope.launch {
                            msg = ZapretCtl.uninstall(target).text
                            installed = ZapretCtl.installedVersions()
                        }
                    }) { Text("Uninstall") }
                },
                dismissButton = { TextButton(onClick = { confirm = null }) { Text("Cancel") } }
            )
        }
        Msg(msg)
    }
}

@Composable
private fun ComponentRow(
    c: Component,
    state: CompState,
    installed: String,
    latest: String,
    failure: String,
    enabled: Boolean,
    onUninstall: () -> Unit,
    onAction: () -> Unit
) {
    val tone = when (state) {
        CompState.Failed, CompState.NotInstalled -> MaterialTheme.colorScheme.error
        CompState.UpdateAvailable, CompState.Updating, CompState.Queued -> MaterialTheme.colorScheme.primary
        CompState.UpToDate -> MaterialTheme.colorScheme.tertiary
        CompState.Installed -> MaterialTheme.colorScheme.onSurfaceVariant
    }
    val action = when (state) {
        CompState.NotInstalled -> "Install"
        else -> "Update"
    }
    AppCard(Modifier.fillMaxWidth()) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(
                Modifier
                    .size(44.dp)
                    .background(tone.copy(alpha = 0.14f), RoundedCornerShape(12.dp)),
                contentAlignment = Alignment.Center
            ) {
                Icon(c.icon, contentDescription = null, tint = tone)
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(c.title, style = MaterialTheme.typography.titleMedium)
                Text(
                    c.note,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
            Text(state.label, style = MaterialTheme.typography.labelMedium, color = tone)
        }
        Text(
            versionLine(installed, latest),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        if (state == CompState.Failed && failure.isNotBlank()) {
            Text(failure, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
        }
        if (state == CompState.UpToDate) {
            OutlinedButton(
                enabled = enabled,
                onClick = onUninstall,
                modifier = Modifier.fillMaxWidth(),
                colors = ButtonDefaults.outlinedButtonColors(contentColor = MaterialTheme.colorScheme.error)
            ) {
                Text("Uninstall")
            }
        } else {
            Button(enabled = enabled, onClick = onAction, modifier = Modifier.fillMaxWidth()) {
                Text(action)
            }
        }
    }
}

private fun versionLine(installed: String, latest: String): String {
    val inst = installed.ifBlank { "-" }
    return if (latest.isBlank() || latest == "unknown") {
        "installed $inst · latest unavailable"
    } else {
        "installed $inst · latest $latest"
    }
}

private fun uninstallNote(target: String): String = when (target) {
    "strategies" -> "Removes the zapret 1 and zapret 2 strategy files and Lua scripts. Your lists are kept."
    "nfqws1" -> "Removes the nfqws binary. The zapret 1 strategies stay."
    "nfqws2" -> "Removes the nfqws2 binary. The zapret 2 strategies stay."
    "dnscrypt" -> "Removes the dnscrypt-proxy binary."
    else -> "Removes the tg-ws-proxy binary."
}

@Composable
private fun IpsetCard(busy: Boolean, enabled: Boolean, onUpdate: () -> Unit) {
    AppCard(Modifier.fillMaxWidth()) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(
                Modifier
                    .size(44.dp)
                    .background(MaterialTheme.colorScheme.primary.copy(alpha = 0.14f), RoundedCornerShape(12.dp)),
                contentAlignment = Alignment.Center
            ) {
                Icon(Icons.Filled.List, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text("IPSet list", style = MaterialTheme.typography.titleMedium)
                Text(
                    "ipset-all.txt for zapret 1 and zapret 2, from the Flowseal repository",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
        Button(enabled = enabled, onClick = onUpdate, modifier = Modifier.fillMaxWidth()) {
            Text(if (busy) "Updating IPSet…" else "Update IPSet list")
        }
    }
}
