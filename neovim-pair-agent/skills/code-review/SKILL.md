---
name: code-review
description: Analyze code quality and provide actionable suggestions. Use when reviewing code, identifying bugs, or improving maintainability.
---

# Code Review Skill

Analyzes code for quality issues and provides actionable suggestions.

## Usage

```bash
/skill:code-review --path <file>
/skill:code-review --dir <directory>
/skill:code-review --filetype <lang>
/skill:code-review --verbose
```

## Arguments

- `--path` - Path to file to review
- `--dir` - Directory to recursively review
- `--filetype` - Filter by language/filetype
- `--verbose` - Show detailed output

## Output Format

Returns JSON with suggestions:

```json
{
  "suggestions": [
    {
      "type": "code_review",
      "severity": "warning",
      "message": "Consider using a more descriptive variable name",
      "code": "var x = ...",
      "fix": "var response_data = ...",
      "line": 42,
      "explanation": "Better variable names improve readability"
    }
  ],
  "explanations": [
    "Better variable names improve readability and maintainability"
  ]
}
```

## Severity Levels

- `hint` - General suggestions
- `info` - Informational messages
- `warning` - Issues that should be addressed
- `error` - Critical issues

## Rules

- Only suggest changes that improve clarity or performance
- Respect existing code style unless it's a bug
- Explain the reasoning for each suggestion
- Provide one-liner fixes when possible
- Consider edge cases and security implications

## Examples

```bash
# Review a single file
/skill:code-review --path src/utils/helpers.js

# Review a directory
/skill:code-review --dir src/

# Review with specific language
/skill:code-review --filetype javascript
```

## Integration

This skill integrates with the pair agent to provide real-time code review as you type.
