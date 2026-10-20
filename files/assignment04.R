library(tidyverse)
library(rvest)
library(polite)

# Static Scraping Practice from Hadley
html <- minimal_html("
                     <h1>This is a heading</h1>
                     <p id='first'>This is a paragraph. I am writing words in this paragraph. </p>
                     <p>This is another paragraph. <b> This sentence is bold</b>
                     <p class='important'>This is an important paragraph</p>")



# robotstxt::paths_allowed("https://rvest.tidyverse.org/articles/starwars.html") # checking scraping permissions
# starwarsfilms <- "https://rvest.tidyverse.org/articles/starwars.html"
# session02 <- polite::bow(starwarsfilms)
# session02 |> read_html()