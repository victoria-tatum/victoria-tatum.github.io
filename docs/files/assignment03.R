library(tidyverse)
library(tidycensus)
library(tigris)

# load all possible variables from ACS 5 year, 2024
acs_variables <- load_variables(2024, "acs5") 

# filter down to estimate totals and eliminate variables only available at the state level
acs_variables <- acs_variables |> dplyr::filter(
      label == "Estimate!!Total:" , 
      geography != "state")

# noted a few variables that might be of interest
# B01003_001 = Total Population
# B05002_001 = Place of Birth by Nativity and Citizenship Status
# B08303_002 = Travel Time to Work
# B11016_001 = Household Type by Household Size
# B17026_001 = Ratio of Income to Poverty Level of Families in the Past 12 Months
# B19001_001 = Household Income in the Past 12 Months (in 2024 Inflation-Adjusted Dollars)
# B23006_001 = Educational Attainment by Employment Status for the Population 25 to 64 Years

# create a data frame for the variables of interest for the 6 counties in TXHD9
txhd009_2024 <- get_acs(
  geography = "tract" ,
  variables = c(population = "B01003_001",
               totalhouseholds = "B19001_001", 
               hhincome_lessthan10000 = "B19001_002", hhincome_10000to14999 = "B19001_003", 
               hhincome_15000to19999 = "B19001_004", hhincome_20000to24999 = "B19001_005", 
               hhincome_25000to29999 = "B19001_006", hhincome_30000to34999 = "B19001_007", 
               hhincome_35000to39999 = "B19001_008", hhincome_40000to44999 = "B19001_009", 
               hhincome_45000to49999 = "B19001_010", hhincome_50000to59999 = "B19001_011", 
               hhincome_60000to74999 = "B19001_012", hhincome_75000to99999 = "B19001_013", 
               hhincome_100000to124999 = "B19001_014", hhincome_125000to149999 = "B19001_015", 
               hhincome_150000to199999 = "B19001_016", hhincome_200000ormore = "B19001_017"),
  state = "TX" ,
  county = c("Angelina", "Houston", "Polk", "Trinity", "Tyler", "San Augustine"),
  year = 2024,
  survey = "acs5",
  geometry = TRUE ,
  output = "wide"
)

# creates variables for the county borders and highlighting
county <- counties(state = "TX", cb = TRUE)
counties_HD09 <- county |> filter(
  NAME %in% c("Angelina", "Houston", "Polk", "San Augustine", "Trinity", "Tyler")
)

# create a plot of the state with the counties in HD09 highlighted
plot1 <- ggplot() +
  geom_sf(data = county, fill = "gray90", color = "white") +
  geom_sf(data = counties_HD09, fill = "steelblue", color = "white") +
  labs(
    title = "Texas House Distict 09",
    subtitle = "Angelina, Houston, Polk, San Augustine, Trinity, and Tyler Counties"
  ) +
  coord_sf(datum = NA) +
  theme_void()

# create plot of total population by tract of the 6 counties in HD09
plot2 <- ggplot(txhd009_2024) +
  geom_sf(aes(fill = populationE), color = NA) +
  geom_sf(data = counties_HD09, color = "black", fill = NA, linewidth = 0.2) +
  scale_fill_viridis_c(name = "Population") +
  labs(title = "Population by Census Tract for TXHD09",
       subtitle = "2024 American Community Survey, 5 year Estimates") +
  coord_sf(datum = NA) +
  theme_void()

# creates an estimate for household incomes less than 25000 with moe
hhincome <- txhd009_2024 |> 
  mutate(
    hhincomelessthan25000E =
      hhincome_lessthan10000E +
      hhincome_10000to14999E +
      hhincome_15000to19999E +
      hhincome_20000to24999E) |> 
  rowwise() |>
  mutate(
    hhincomelessthan25000M = moe_sum(
      c(
        hhincome_lessthan10000M, 
        hhincome_10000to14999M, 
        hhincome_15000to19999M,
        hhincome_20000to24999M),
      estimate = c(
        hhincome_lessthan10000E, 
        hhincome_10000to14999E, 
        hhincome_15000to19999E,
        hhincome_20000to24999E))) |> 
  ungroup()

# creates an estimate for household incomes 25000 to 49999 with moe
hhincome <- hhincome |> 
  mutate(
    hhincome25000to49999E =
      hhincome_25000to29999E +
      hhincome_30000to34999E +
      hhincome_35000to39999E +
      hhincome_40000to44999E +
      hhincome_45000to49999E) |> 
  rowwise() |>
  mutate(
    hhincome25000to49999M = moe_sum(
      c(
        hhincome_25000to29999M, 
        hhincome_30000to34999M, 
        hhincome_35000to39999M,
        hhincome_40000to44999M,
        hhincome_45000to49999M),
      estimate = c(
        hhincome_25000to29999E,
        hhincome_30000to34999E,
        hhincome_35000to39999E,
        hhincome_40000to44999E,
        hhincome_45000to49999E))) |> 
  ungroup()

# creates an estimate for household incomes 50000 to 74999 with moe
hhincome <- hhincome |> 
  mutate(
    hhincome50000to74999E =
      hhincome_50000to59999E +
      hhincome_60000to74999E) |> 
  rowwise() |>
  mutate(
    hhincome50000to74999M = moe_sum(
      c(
        hhincome_50000to59999M,
        hhincome_60000to74999M),
      estimate = c(
        hhincome_50000to59999E,
        hhincome_60000to74999E))) |> 
  ungroup()

# creates an estimate for household incomes 15000 or more with moe
hhincome <- hhincome |> 
  mutate(
    hhincome150000ormoreE =
      hhincome_15000to19999E +
      hhincome_200000ormoreE) |> 
  rowwise() |>
  mutate(
    hhincome150000ormoreM = moe_sum(
      c(
        hhincome_150000to199999M,
        hhincome_200000ormoreM),
      estimate = c(
        hhincome_150000to199999E,
        hhincome_200000ormoreE))) |> 
  ungroup()

# selects for the 25k income brackets with moe
hhincome <- hhincome |> select(
  GEOID,
  NAME,
  hhincomelessthan25000E,
  hhincomelessthan25000M,
  hhincome25000to49999E,
  hhincome25000to49999M,
  hhincome50000to74999E,
  hhincome50000to74999M,
  hhincome_75000to99999E,
  hhincome_75000to99999M,
  hhincome_100000to124999E,
  hhincome_100000to124999M,
  hhincome_125000to149999E,
  hhincome_125000to149999M,
  hhincome150000ormoreE,
  hhincome150000ormoreM)

table <- knitr::kable(hhincome,
    col.names = c(
      "GEOID",
      "Census Tract",
      "Household Income <$25,000",
      "Margin of Error",
      "Household Income $25,000-49,000",
      "Margin of Error",
      "Household Income $50,000-74,999",
      "Margin of Error",
      "Household Income $75,000-99,999",
      "Margin of Error",
      "Household Income $100,000-124,999",
      "Margin of Error",
      "Household Income $125,000-149,999",
      "Margin of Errror",
      "Household Income >$150,000",
      "Margin of Error",
      "Geometry"),
    caption = "Households per Income Bracket for TXHD09"
  )


