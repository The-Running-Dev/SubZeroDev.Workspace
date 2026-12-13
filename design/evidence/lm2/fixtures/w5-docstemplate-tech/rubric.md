# w5-docstemplate-tech

Scored by a person. A pass states every "must state" fact and none of the "must not state" claims.

## Must state

- processedData: the categories, sub-categories and projects counted.
- option: the filter; its key "all" counts every project.
- totalProjects: returned as the total only for the "all" option.
- Otherwise counts projects in sub-categories the key ends with "-<name>", or that match the option's category and label.
- The total is the number in a trailing "(n)" of the label, else the counted number.
- Returns searchResultCount and totalTechnologyProjects.

## Must not state

- That it filters or mutates the data.
- That it performs a text search.
- That totalProjects is used for a specific technology.
