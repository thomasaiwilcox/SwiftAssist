import * as path from 'path';
import * as vscode from 'vscode';
import {
    LanguageClient,
    LanguageClientOptions,
    ServerOptions,
    TransportKind
} from 'vscode-languageclient/node';

let client: LanguageClient | undefined;
let outputChannel: vscode.OutputChannel | undefined;
let traceChannel: vscode.OutputChannel | undefined;

function setting<T>(key: string, fallback: T): T {
    const primary = vscode.workspace.getConfiguration('swiftassist');
    const inspection = primary.inspect<T>(key);
    const explicitlyConfigured = inspection?.workspaceFolderValue ??
        inspection?.workspaceValue ?? inspection?.globalValue;
    if (explicitlyConfigured !== undefined) {
        return explicitlyConfigured;
    }
    return vscode.workspace.getConfiguration('strictswift').get<T>(
        key,
        primary.get<T>(key, fallback)
    );
}

export async function activate(context: vscode.ExtensionContext) {
    console.log('SwiftAssist extension is activating...');
    
    // Store context for restart functionality
    extensionContext = context;
    
    // Create output channels once (reused across restarts)
    if (!outputChannel) {
        outputChannel = vscode.window.createOutputChannel('SwiftAssist');
    }
    if (!traceChannel) {
        traceChannel = vscode.window.createOutputChannel('SwiftAssist Trace');
    }
    outputChannel.appendLine('SwiftAssist extension starting...');

    // Register commands
    context.subscriptions.push(
        vscode.commands.registerCommand('swiftassist.restart', restartServer),
        vscode.commands.registerCommand('swiftassist.analyze', analyzeCurrentFile),
        vscode.commands.registerCommand('swiftassist.showProfile', showCurrentProfile),
        vscode.commands.registerCommand('swiftassist.generateConfig', generateConfigFile),
        vscode.commands.registerCommand('strictswift.restart', restartServer),
        vscode.commands.registerCommand('strictswift.analyze', analyzeCurrentFile),
        vscode.commands.registerCommand('strictswift.showProfile', showCurrentProfile),
        vscode.commands.registerCommand('strictswift.generateConfig', generateConfigFile)
    );
    
    // Watch for configuration changes
    context.subscriptions.push(
        vscode.workspace.onDidChangeConfiguration(e => {
            if (e.affectsConfiguration('swiftassist') || e.affectsConfiguration('strictswift')) {
                vscode.window.showInformationMessage(
                    'SwiftAssist configuration changed. Restart the language server for changes to take effect.',
                    'Restart'
                ).then(selection => {
                    if (selection === 'Restart') {
                        restartServer();
                    }
                });
            }
        })
    );

    // Start the language server
    await startServer(context);
}

export function deactivate(): Thenable<void> | undefined {
    if (!client) {
        return undefined;
    }
    return client.stop();
}

async function startServer(context: vscode.ExtensionContext): Promise<void> {
    if (!setting<boolean>('enable', true)) {
        console.log('SwiftAssist is disabled');
        return;
    }

    // Find the server executable
    let serverPath: string | undefined = setting<string>('serverPath', '');
    if (!serverPath) {
        // Try to find in PATH or common locations
        serverPath = await findServerExecutable();
    }

    if (!serverPath) {
        const installAction = 'Show Installation Instructions';
        const settingsAction = 'Open Settings';
        const result = await vscode.window.showWarningMessage(
            'SwiftAssist language server not found.',
            installAction,
            settingsAction
        );
        
        if (result === installAction) {
            const instructions = `# SwiftAssist LSP Installation

## Option 1: Build from source
\`\`\`bash
git clone https://github.com/thomasaiwilcox/SwiftAssist.git
cd SwiftAssist
swift build --product swiftassist-lsp -c release
sudo cp .build/release/swiftassist-lsp /usr/local/bin/
\`\`\`

## Option 2: Set path manually
1. Open VS Code Settings (Cmd+,)
2. Search for "swiftassist.serverPath"
3. Set the full path to your swiftassist-lsp binary
`;
            const doc = await vscode.workspace.openTextDocument({
                content: instructions,
                language: 'markdown'
            });
            await vscode.window.showTextDocument(doc);
        } else if (result === settingsAction) {
            await vscode.commands.executeCommand('workbench.action.openSettings', 'swiftassist.serverPath');
        }
        return;
    }

    // Server options
    const serverOptions: ServerOptions = {
        run: {
            command: serverPath,
            transport: TransportKind.stdio
        },
        debug: {
            command: serverPath,
            transport: TransportKind.stdio
        }
    };

    // Build initialization options from VS Code settings
    const initializationOptions = {
        profile: setting<string>('profile', 'standard'),
        useEnhancedRules: setting<boolean>('useEnhancedRules', false),
        analysisScope: setting<string>('analysisScope', 'production'),
        testPolicy: setting<string>('testPolicy', 'relaxed'),
        rules: {
            safety: {
                enabled: setting<boolean>('rules.safety.enabled', true),
                severity: setting<string>('rules.safety.severity', 'error')
            },
            concurrency: {
                enabled: setting<boolean>('rules.concurrency.enabled', true),
                severity: setting<string>('rules.concurrency.severity', 'error')
            },
            memory: {
                enabled: setting<boolean>('rules.memory.enabled', true),
                severity: setting<string>('rules.memory.severity', 'error')
            },
            architecture: {
                enabled: setting<boolean>('rules.architecture.enabled', true),
                severity: setting<string>('rules.architecture.severity', 'warning')
            },
            complexity: {
                enabled: setting<boolean>('rules.complexity.enabled', true),
                severity: setting<string>('rules.complexity.severity', 'warning')
            },
            performance: {
                enabled: setting<boolean>('rules.performance.enabled', true),
                severity: setting<string>('rules.performance.severity', 'hint')
            }
        },
        excludePaths: setting<string[]>('excludePaths', []),
        includePaths: setting<string[]>('includePaths', []),
        // Threshold settings - passed as both nested and flat for compatibility
        thresholds: {
            maxFileLines: setting<number>('maxFileLines', 200),
            maxFunctionLines: setting<number>('maxFunctionLines', 50),
            maxCyclomaticComplexity: setting<number>('maxCyclomaticComplexity', 10)
        },
        // Also pass as flat settings for simpler LSP parsing
        maxFileLines: setting<number>('maxFileLines', 200),
        maxFunctionLines: setting<number>('maxFunctionLines', 50),
        maxCyclomaticComplexity: setting<number>('maxCyclomaticComplexity', 10)
    };

    // Client options
    const clientOptions: LanguageClientOptions = {
        documentSelector: [{ scheme: 'file', language: 'swift' }],
        synchronize: {
            fileEvents: vscode.workspace.createFileSystemWatcher('**/*.swift'),
            configurationSection: 'swiftassist'
        },
        initializationOptions,
        outputChannel: outputChannel,
        traceOutputChannel: traceChannel
    };

    // Create and start the client
    client = new LanguageClient(
        'swiftassist',
        'SwiftAssist Language Server',
        serverOptions,
        clientOptions
    );

    try {
        await client.start();
        console.log('SwiftAssist language server started successfully');
    } catch (error) {
        console.error('Failed to start SwiftAssist language server:', error);
        vscode.window.showErrorMessage(`Failed to start SwiftAssist: ${error}`);
    }
}

async function findServerExecutable(): Promise<string | undefined> {
    // Common locations to check
    const possiblePaths = [
        // From Swift build
        '.build/debug/swiftassist-lsp',
        '.build/release/swiftassist-lsp',
        '.build/debug/strictswift-lsp',
        '.build/release/strictswift-lsp',
        // Installed globally
        '/usr/local/bin/swiftassist-lsp',
        '/opt/homebrew/bin/swiftassist-lsp',
        '/usr/local/bin/strictswift-lsp',
        '/opt/homebrew/bin/strictswift-lsp',
        // In workspace
        'swiftassist-lsp',
        'strictswift-lsp'
    ];

    // Check workspace folders first
    const workspaceFolders = vscode.workspace.workspaceFolders;
    if (workspaceFolders) {
        for (const folder of workspaceFolders) {
            for (const relativePath of possiblePaths) {
                const fullPath = path.join(folder.uri.fsPath, relativePath);
                if (await fileExists(fullPath)) {
                    return fullPath;
                }
            }
        }
    }

    // Check absolute paths
    for (const absolutePath of possiblePaths.filter(p => p.startsWith('/'))) {
        if (await fileExists(absolutePath)) {
            return absolutePath;
        }
    }

    // Try to find using 'which' command
    for (const executable of ['swiftassist-lsp', 'strictswift-lsp']) {
        try {
            const { execFile } = require('child_process');
            const result = await new Promise<string>((resolve, reject) => {
                execFile('which', [executable], (error: Error | null, stdout: string) => {
                    if (error) reject(error);
                    else resolve(stdout.trim());
                });
            });
            if (result) return result;
        } catch {
            // Try the compatibility executable next.
        }
    }

    return undefined;
}

async function fileExists(filePath: string): Promise<boolean> {
    try {
        await vscode.workspace.fs.stat(vscode.Uri.file(filePath));
        return true;
    } catch {
        return false;
    }
}

// Store extension context for restart
let extensionContext: vscode.ExtensionContext | undefined;

async function restartServer(): Promise<void> {
    outputChannel?.appendLine('Restarting SwiftAssist language server...');
    vscode.window.showInformationMessage('Restarting SwiftAssist language server...');
    
    if (client) {
        try {
            outputChannel?.appendLine('Stopping current server...');
            // Stop the client and wait for it to fully terminate
            await client.stop();
            outputChannel?.appendLine('Server stopped');
        } catch (error) {
            console.error('Error stopping client:', error);
            outputChannel?.appendLine(`Error stopping client: ${error}`);
            // Continue with restart even if stop failed
        }
        client = undefined;
    }
    
    // Small delay to ensure the old process is fully terminated
    await new Promise(resolve => setTimeout(resolve, 500));
    
    if (extensionContext) {
        try {
            outputChannel?.appendLine('Starting new server instance...');
            await startServer(extensionContext);
            outputChannel?.appendLine('Server restarted successfully');
            vscode.window.showInformationMessage('SwiftAssist language server restarted successfully');
        } catch (error) {
            console.error('Error restarting server:', error);
            outputChannel?.appendLine(`Error restarting server: ${error}`);
            vscode.window.showErrorMessage(`Failed to restart SwiftAssist language server: ${error}`);
        }
    } else {
        vscode.window.showErrorMessage('Cannot restart: extension context not available');
    }
}

async function analyzeCurrentFile(): Promise<void> {
    const editor = vscode.window.activeTextEditor;
    if (!editor || editor.document.languageId !== 'swift') {
        vscode.window.showWarningMessage('Please open a Swift file to analyze');
        return;
    }

    // Trigger a save to get fresh diagnostics
    await editor.document.save();
    vscode.window.showInformationMessage('SwiftAssist analysis triggered');
}

async function showCurrentProfile(): Promise<void> {
    const profile = setting<string>('profile', 'standard');
    
    const profileDescriptions: { [key: string]: string } = {
        'standard': 'Standard - Balanced deterministic checks and advisory review leads',
        'apple-app': 'Apple App - Apple-platform application defaults',
        'server': 'Server - Backend and service defaults',
        'library': 'Library - Public library and framework defaults',
        'critical': 'Critical - Strictest deterministic policy'
    };
    
    const categories = ['safety', 'concurrency', 'memory', 'architecture', 'complexity', 'performance'];
    let details = `**Current Profile:** ${profileDescriptions[profile] || profile}\n\n`;
    details += '### Rule Categories\n\n';
    
    for (const cat of categories) {
        const enabled = setting<boolean>(`rules.${cat}.enabled`, true);
        const severity = setting<string>(`rules.${cat}.severity`, 'warning');
        const emoji = enabled ? '✅' : '❌';
        details += `${emoji} **${cat.charAt(0).toUpperCase() + cat.slice(1)}**: ${enabled ? severity : 'disabled'}\n`;
    }
    
    const doc = await vscode.workspace.openTextDocument({
        content: details,
        language: 'markdown'
    });
    await vscode.window.showTextDocument(doc, { preview: true });
}

async function generateConfigFile(): Promise<void> {
    const profile = setting<string>('profile', 'standard');
    
    const configContent = `# SwiftAssist Configuration
# Generated from VS Code settings

schema: 2
profile: ${profile}

rules:
  safety:
    enabled: ${setting<boolean>('rules.safety.enabled', true)}
    severity: ${setting<string>('rules.safety.severity', 'error')}
  
  concurrency:
    enabled: ${setting<boolean>('rules.concurrency.enabled', true)}
    severity: ${setting<string>('rules.concurrency.severity', 'error')}
  
  memory:
    enabled: ${setting<boolean>('rules.memory.enabled', true)}
    severity: ${setting<string>('rules.memory.severity', 'error')}
  
  architecture:
    enabled: ${setting<boolean>('rules.architecture.enabled', true)}
    severity: ${setting<string>('rules.architecture.severity', 'warning')}
  
  complexity:
    enabled: ${setting<boolean>('rules.complexity.enabled', true)}
    severity: ${setting<string>('rules.complexity.severity', 'warning')}
  
  performance:
    enabled: ${setting<boolean>('rules.performance.enabled', true)}
    severity: ${setting<string>('rules.performance.severity', 'hint')}

exclude:
${(setting<string[]>('excludePaths', []) || []).map(p => `  - "${p}"`).join('\n')}

# Uncomment to include only specific paths
# include:
#   - "Sources/**"
#   - "Tests/**"
`;

    const workspaceFolders = vscode.workspace.workspaceFolders;
    if (!workspaceFolders || workspaceFolders.length === 0) {
        // No workspace, just show the content
        const doc = await vscode.workspace.openTextDocument({
            content: configContent,
            language: 'yaml'
        });
        await vscode.window.showTextDocument(doc);
        return;
    }

    const configPath = vscode.Uri.joinPath(workspaceFolders[0].uri, '.swiftassist.yml');
    
    try {
        await vscode.workspace.fs.stat(configPath);
        // File exists, ask to overwrite
        const overwrite = await vscode.window.showWarningMessage(
            '.swiftassist.yml already exists. Overwrite?',
            'Overwrite',
            'Cancel'
        );
        if (overwrite !== 'Overwrite') {
            return;
        }
    } catch {
        // File doesn't exist, proceed
    }

    await vscode.workspace.fs.writeFile(configPath, Buffer.from(configContent, 'utf8'));
    const doc = await vscode.workspace.openTextDocument(configPath);
    await vscode.window.showTextDocument(doc);
    vscode.window.showInformationMessage('Created .swiftassist.yml configuration file');
}
