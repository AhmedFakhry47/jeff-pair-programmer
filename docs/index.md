# Project Documentation

This directory contains all project documentation, including:
- **Product Requirement Documents (PRD)** - Product specifications and requirements
- **Issues** - Bug reports, feature requests, and technical issues
- **Architecture** - System design and technical decisions
- **API Docs** - API specifications and integration guides

---

## Active Documentation

### PRDs
- [PRD 001: Pair Programming Workspace](./prd/001-pair-programming-workspace.md) - Main product requirement document
- [PRD 002: Repository Remediation](./prd/002-repository-remediation.md) - Defect inventory and the plan to make the repo work

### Issues

See the **[issue index](./issues/README.md)** for the full list and suggested order.

- Open: [ISS-011](./issues/011-decide-fate-of-src-workspace.md), [ISS-010](./issues/010-repo-hygiene-and-ci.md), [ISS-008](./issues/008-js-workspace-toolchain-broken.md), [ISS-009](./issues/009-vacuous-test-and-this-binding.md), [ISS-001](./issues/001-need-scaffolder-skill.md)
- Resolved: ISS-002 … ISS-007 (neovim-pair-agent remediation)

### Product documentation
- [neovim-pair-agent](../neovim-pair-agent/docs/index.md) - the working product in this repository

### Templates
- [PRD Template](./prd/prd-template.md) - Template for creating new PRDs
- [Issue Template](./issues/issue-template.md) - Template for creating new issues

### Architecture
- [Architecture Index](./architecture/README.md) - System architecture overview

---

## Quick Navigation

| Category | Location | Description |
|----------|----------|-------------|
| PRDs | [`./prd/`](./prd/) | Product requirements and specifications |
| Issues | [`./issues/`](./issues/README.md) | Bug reports, features, and technical issues |
| Architecture | [`./architecture/`](./architecture/README.md) | System design and recorded decisions |
| API | [`./api/`](./api/README.md) | The plugin's Lua API |
| Plugin docs | [`../neovim-pair-agent/docs/`](../neovim-pair-agent/docs/index.md) | Install, configure, API reference |

---

## Documentation Guidelines

### Writing PRDs
1. Use the [PRD Template](./prd/prd-template.md)
2. Include clear objectives and success metrics
3. Link to related issues and documentation
4. Maintain version control and revision history

### Writing Issues
1. Use the [Issue Template](./issues/issue-template.md)
2. Provide clear reproduction steps
3. Include impact assessment
4. Link to relevant PRDs and other issues

### General Best Practices
- Keep documentation organized and searchable
- Update documents when requirements change
- Maintain consistent formatting
- Use descriptive titles and clear structure

---

## Revision History

| Version | Date | Author | Changes |
|---------|------|--------|---------|
| 1.0.0 | 2024-01-15 | Jeff | Initial documentation structure |
| 1.1.0 | 2025-01-01 | Jeff | Added PRD-002 and ISS-002…011; removed links to documents that were never written |
